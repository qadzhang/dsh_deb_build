# DeepSeek Harness 桌面端 Linux 打包项目

在 Linux x86-64 上构建 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 桌面端的 **AppImage** 和 **deb** 安装包，目标机器是 UOS V20 及以上的 x86 电脑。

项目包含三部分：

| 部分 | 内容 |
| --- | --- |
| `patches/` | 对上游源码的修改：Linux 窗口修正、系统托盘、默认插件、Linux 电脑操作驱动 |
| `scripts/` | 编译脚本：应用补丁、安装依赖、构建 AppImage、转成 deb |
| `docs/` | 说明书：环境准备、编译、生成 deb、源码修改说明、验证与常见问题 |

本项目由运行在 ZCode 里的 GLM-5.4 完成：需求由人提出，取舍由人决定；构建脚本、源码补丁的编写，以及构建、测试和文档整理，都由模型执行。上游 DeepSeek Harness 的源码属于其原作者，本项目只提供对它的修改和打包方式。

## 这个项目解决了什么

在 Linux 桌面上直接运行上游打出来的包，有三个问题，本项目逐一处理：

1. **窗口顶部有一条菜单栏**（里面有“应用”“Edit”两项）。Windows 和 macOS 没有这个问题，Linux 上不需要，现在隐藏，快捷键照常可用。
2. **任务栏里显示的不是应用图标**（没有鲸鱼图标，窗口也无法和启动器里的条目关联）。现在窗口带鲸鱼图标，窗口类名为 `deepseek-harness`。
3. **系统托盘里没有图标**。关闭窗口在 Linux 上只是隐藏，原本只能靠再次启动找回。现在托盘常驻图标，右键菜单里是原来“应用”菜单的各项命令。

另外，打包时默认启用了几组官方插件；带上五个第三方插件（其中 `dsh-agent-teams` 提供 ZCode 那样的子智能体协作），并把官方的 Linux 电脑操作驱动并入可选插件。这六项都是**装进包里、默认不启用**，在应用的插件页里自行打开。

## 目录结构

```
dsh_deb_build/
├── README.md                     本文
├── patches/                      源码补丁
│   ├── 0001-linux-menu-bar-window-icon-and-system-tray.patch
│   ├── 0002-default-plugins-and-market-index.patch
│   ├── 0003-local-host-request-retry.patch
│   ├── 0004-office-preview-cjk-fonts.patch
│   ├── 0005-computer-use-linux-cua-driver.patch
│   └── 0006-bundled-third-party-plugins-listed.patch
├── scripts/
│   ├── build-all.sh              一条命令完成全部流程
│   ├── build-watchdog.sh         在内存看护下构建：内存见底时中止，避免整机卡死
│   ├── build-appimage.sh         构建 AppImage（核心脚本）
│   ├── appimage-to-deb.sh        把 AppImage 转成 deb
│   ├── verify-deb.sh             校验生成的 deb
│   ├── apply-patches.sh          应用或撤销补丁（必要时三方合并）
│   ├── install-deps.sh           安装依赖
│   ├── make-patches.sh           修改源码后重新生成补丁
│   ├── extend-package-set.mjs    把第三方插件加入软件包集合
│   ├── mark-bundled-plugins.mjs  把第三方插件登记进安装清单（这样应用才认得它们）
│   ├── seed-runtime-cache.mjs    用国内镜像预置运行时下载缓存（内置 Node、CPython、Python 轮子）
│   ├── reseal-runtime.ts         核对并修正运行时封印
│   ├── package-diff.mjs          找出没有进入包内的文件
│   ├── verify-tray.sh            检查托盘图标与菜单（只读）
│   ├── scan-elf-versions.sh      扫描各文件的 glibc 需求，判断 UOS 兼容性
│   ├── compare-asar.mjs          比较两次打包的结果
│   ├── cutloopback.c             测试垫片：模拟本机连接被掐断，用来验证补丁 0003
│   └── common.sh                 公共函数与环境变量
├── third-party-plugins.list      第三方插件清单（名称、版本、下载地址、校验值）
├── dist/                         最终产物
└── docs/                         说明书
```

运行后还会出现两个目录，都已在 `.gitignore` 中：`cache/`（下载缓存）和 `.tools/`（pnpm 垫片）。

## 快速开始

```sh
# 1. 把上游源码放在与本项目同级的目录，并切到补丁的基线提交
git clone https://github.com/deepseek-ai/deepseek-harness ../deepseek-harness
git -C ../deepseek-harness checkout dsh-v0.3.0-rc.4

# 2. 用国内镜像把内置 Node、CPython、Python 轮子预先放进构建缓存（可选，推荐）
#    官方源在国内很慢；每个文件都按上游锁文件的 SHA-256 核对，见 docs/01 的“镜像与网络”
node scripts/seed-runtime-cache.mjs        # 源码不在同级目录时先 export DSH_SOURCE_DIR=...

# 3. 一条命令完成：应用补丁 → 安装依赖 → 构建 AppImage → 转成 deb
scripts/build-all.sh

# 以后只改了 apps/desktop 下的源码，想快速出新包：
scripts/build-all.sh --quick
```

源码不在同级目录时，用环境变量指定：`DSH_SOURCE_DIR=/path/to/deepseek-harness scripts/build-all.sh`。

## 产物

都在 `dist/` 下，校验值汇总在 `dist/SHA256SUMS`：

| 文件 | 说明 |
| --- | --- |
| `deepseek-harness-<版本>-linux-x86_64-unsigned.AppImage` | 免安装，双击运行 |
| `deepseek-harness_<版本>-1_amd64.deb` | 安装包，装到 `/opt/deepseek-harness` |

两者内容相同：deb 装的就是 AppImage 解压后的文件，一个字节没改。

## 已知问题

- **启动后只有托盘图标、没有窗口，或弹出“应用无法启动或已意外停止”；点击文件后预览区空着；构建自检报 `packaged frontend smoke failed`**。三个现象是同一个原因：会检查本机连接的安全软件或代理（排查用的那台机器上是 Dr.Web）把界面进程发往后台服务的本机请求扣住或掐断，而应用的两端全靠本机 HTTP 请求通信。补丁 `0003` 让只做读取的请求在连接被掐断后自动重发，装上以后启动和预览都能扛住；根本的办法仍然是不让这类软件检查本机回环连接。构建自检脚本不在补丁的保护范围内，失败时重跑一次。带操作或上传的请求仍然只发一次（后台不对请求去重，重发会让操作做两遍），被掐断时页面会提示失败，需要手动重试。详见 [05 验证与常见问题](docs/05-验证与常见问题.md)。
- **点开 `.doc` 等老式 Office 文件的预览，汉字是空白**：只有数字和英文，也没有“缺失字体”的提示；`.docx`、`.pptx`、`.xlsx` 不受影响。原因是内置的文档转换引擎在 Linux 上不使用系统字体，而老式二进制格式不声明字体，引擎就一种中文字体都不导入。补丁 `0004` 让应用在每次转换前导入一组常见的中日韩字体，详见 [04 源码修改说明](docs/04-源码修改说明.md)。
- **2026-12-18 之前打的包里，第三方插件在插件页里看不到**（dshmarket、dsh-cost-meter 等）。应用只认官方可选清单里的插件和用户自己安装的插件，装进运行时目录的三方插件两样都不是。现在的构建会先把它们登记进安装清单，补丁 `0006` 再让插件页把“安装自带的”列出来，详见 [02 编译 AppImage](docs/02-编译AppImage.md)。
- **电脑操作驱动在 UOS V20 上用不了**。它的原生库要求 glibc 2.30，UOS V20 是 2.28；只支持 X11；Linux 上也没有系统级的授权确认，打开插件后模型就能直接控制鼠标键盘。它默认不启用，不开就不影响别的功能，详见 [02 编译 AppImage](docs/02-编译AppImage.md)。
- **终端里打印的网页链接不能用浏览器打开**：桌面版只通过自己的窗口访问界面，这是设计如此，AppImage 和 deb 都一样。

## 文档

| 文档 | 内容 |
| --- | --- |
| [docs/01-环境准备.md](docs/01-环境准备.md) | 系统要求、软件清单、源码、镜像与网络、可调参数 |
| [docs/02-编译AppImage.md](docs/02-编译AppImage.md) | 构建流程、一键与分步、第三方插件、快速重打包、已知问题 |
| [docs/03-生成deb.md](docs/03-生成deb.md) | 转换原理、包内容、安装卸载、依赖、可改项 |
| [docs/04-源码修改说明.md](docs/04-源码修改说明.md) | 六个补丁各改了什么、改后的行为、如何维护 |
| [docs/05-验证与常见问题.md](docs/05-验证与常见问题.md) | 验证清单、常见问题、UOS 兼容性 |

## 与上游版本的对应关系

| 项 | 值 |
| --- | --- |
| 上游仓库 | `https://github.com/deepseek-ai/deepseek-harness` |
| 补丁基线提交 | `22a53e17f6`（2026-12-17，`dsh-v0.3.0-rc.4` 发布提交） |
| 应用版本 | `0.3.0-rc.4` |
| Electron / electron-builder | `44.11.5` / `26.17.0` |
| Node / pnpm | `24.22.3`（随包内置）/ `11.28.5` |

补丁只保证能应用在基线提交上。上一个基线是 `0.3.0-rc.2`（`3c8592f541`）；从 rc.2 迁到 rc.4 时四个补丁都没有冲突，直接在 rc.4 上重新生成，并新增了补丁 `0005`（Linux 电脑操作驱动）和 `0006`（让插件页列出安装自带的三方插件）。更早一次从 rc.1 迁到 rc.2 时，补丁 0001 只有 `apps/desktop/README.i18n.yaml` 一处冲突（上游和补丁改了同一节文档），按合并后的正文重新记录了哈希，做法见 [04 源码修改说明](docs/04-源码修改说明.md)。上游更新后运行 `scripts/apply-patches.sh`：上游改的和补丁改的不是同一处时会自动三方合并；是同一处时脚本报“与当前源码有冲突”并停下，手工合并后再运行 `scripts/make-patches.sh` 重新生成补丁。

## 关于 `dist/` 是否提交到 GIT

`.gitignore` 默认**忽略 `dist/`**。原因：两个产物合计约 800 MB，超过 GitHub 单文件 100 MB 的硬限制，直接推会被拒绝，而且写进历史后很难清除。

确实要把产物入库时（例如自建的 Git 服务没有大小限制），二选一：

```sh
git add -f dist/*                                       # 强制加入本次产物
git lfs track "dist/*" && git add .gitattributes dist/* # 或改用 Git LFS
```

更常见的做法是把产物作为 GIT 服务的 Release 附件发布，仓库里只放脚本和补丁。
