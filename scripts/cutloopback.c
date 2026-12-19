// 测试垫片：模拟“本机连接被中间环节掐断”，用来验证补丁 0003（本机请求自动重发）。
//
// 拦截 connect()：对发往 127.0.0.1、端口不小于 FAULT_MIN_PORT 的连接，每 FAULT_EVERY 个里有
// FAULT_EVERY-1 个在建立后立刻被关闭（读写两端都停掉），客户端看到的就是“连接被另一边关闭”。
// 只对以 LD_PRELOAD 方式启动的进程及其子进程生效，不改系统，不碰其它程序。
//
//   FAULT_MIN_PORT  生效的最小目标端口（默认 20000），用来只命中后台服务的端口
//   FAULT_EVERY     几个里留一个（默认 2：一半被掐）；0 表示不掐
//   FAULT_SKIP      跳过最前面的几个连接（默认 0）
//
// 编译：gcc -shared -fPIC -o cutloopback.so scripts/cutloopback.c -ldl
// 用法见 docs/05-验证与常见问题.md 的“模拟本机连接被掐断”。
#define _GNU_SOURCE
#include <dlfcn.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <unistd.h>

static unsigned setting(const char *name, unsigned fallback) {
  const char *text = getenv(name);
  return text == NULL ? fallback : (unsigned)atoi(text);
}

int connect(int fd, const struct sockaddr *address, socklen_t length) {
  static int (*real)(int, const struct sockaddr *, socklen_t) = NULL;
  if (real == NULL) real = dlsym(RTLD_NEXT, "connect");
  const int result = real(fd, address, length);
  if (address == NULL || address->sa_family != AF_INET) return result;
  const struct sockaddr_in *in = (const struct sockaddr_in *)address;
  const unsigned port = ntohs(in->sin_port);
  const unsigned min_port = setting("FAULT_MIN_PORT", 20000);
  const unsigned every = setting("FAULT_EVERY", 2);
  if (port < min_port || every < 2) return result;
  static unsigned count = 0;
  count += 1;
  if (count <= setting("FAULT_SKIP", 0) || count % every == 0) return result;
  shutdown(fd, SHUT_RDWR);
  return result;
}
