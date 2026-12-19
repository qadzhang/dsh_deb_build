# 02 编译 AppImage

核心脚本是 `scripts/build-appimage.sh`。`scripts/build-all.sh` 只是先调用它，再把结果转成 deb。

## 流程总览

| 阶段 | 做什么 | full 模式 | quick 模式 |
| --- | --- | --- | --- |
| 1 | 应用 `patches/` 下的补丁 | 是 | 是 |
| 2 | 安装依赖（`pnpm install --frozen-lockfile`） | 是 | 否 |
| 3 | 上游官方一键构建 | 是 | 否 |
| 4 | 准备软件包集合 | 是 | 是 |
| 5 | 把第三方插件加入软件包集合 | 是 | 是 |
| 6 | 装配 dsh 运行时 | 是 | 是 |
| 7 | 去掉不会被打包的空占位文件 | 是 | 是 |
| 8 | 把第三方插件登记进安装清单 | 是 | 是 |
| 9 | 核对运行时封印 | 是 | 是 |
| 10 | 构建桌面端（`apps/desktop`） | 是 | 是 |
| 11 | electron-builder 打包，并确认运行时里的文件都进了包 | 是 | 是 |
| 12 | 打包后自检 | 是 | 是 |
| 13 | 把产物复制到 `dist/`，重写 `SHA256SUMS` | 是 | 是 |

带 `--no-third-party` 时跳过第 4 到第 9 阶段。

## 用法

```sh
scripts/build-appimage.sh                 # 完整构建（默认 full 模式）
scripts/build-appimage.sh --mode quick    # 只重新打包
scripts/build-appimage.sh --no-third-party
scripts/build-appimage.sh --without-default-plugins
scripts/build-appimage.sh -h              # 查看全部选项
```

| 选项 | 含义 |
| --- | --- |
| `--mode full` | 默认值。从安装依赖开始，适合第一次构建，或依赖、`apps/desktop` 之外的源码有变动时 |
| `--mode quick` | 假定依赖和运行时资源已就绪，跳过第 2、3 阶段。改了 `apps/desktop` 下的源码后用它，约 2 分钟出新包 |
| `--no-third-party` | 不加入第三方插件。此时 full 模式直接采用官方一键构建的产物，不再重新打包 |
| `--repack-only` | 不重新装配运行时，直接构建桌面端并打包。只用于 quick 模式 |
| `--no-patch` | 不应用补丁 |
| `--no-install` | 不安装依赖（只对 full 模式有效） |
| `--without-default-plugins` | 应用补丁时跳过 `0002`，即不默认启用额外插件 |

## 为什么要分成“基础构建”和“重新打包”两段

上游的官方一键命令 `pnpm run package:desktop:linux:x64:local` 会连续完成下面这些步骤，中间不停：

```
构建 → 打本地包 → 准备运行时 → 准备软件包集合 → 装配 dsh 运行时 → electron-builder → 自检
```

第三方插件要写进“软件包集合”，而一键命令生成集合后立刻就拿它去装配运行时，中间插不进去。所以带第三方插件时，脚本先用一键命令把依赖和运行时资源都准备好，再把后半段（上表第 4 到第 12 阶段）单独跑一遍。

## 分步说明

### 第 3 阶段：官方一键构建

```sh
cd <源码目录> && pnpm run package:desktop:linux:x64:local
```

这是上游支持的本地未签名构建方式，不需要任何密钥。首次运行会下载 Electron 44.11.5、Node 24.22.3、CPython 3.12 及若干 Python 包，约 1 GB；之后走缓存。其中 Node、CPython 和 Python 包的下载地址是上游写死的官方源，国内很慢，构建前先运行 `node scripts/seed-runtime-cache.mjs`，用国内镜像把它们放进缓存（见 [01 环境准备](01-环境准备.md) 的“镜像与网络”）。

它的最后一步是自检：用打好的包启动一次运行时，验证插件安装卸载和 Office 文档转换。日志里出现下面几行就说明自检通过：

```
desktop runtime: CLI offline plugin installation and removal passed
desktop runtime: packaged Office skills listed and loaded
desktop runtime: DOCX, XLSX, PPTX to PDF, image rendering, conversion, and recalculation passed
```

### 第 4 到第 9 阶段：加入第三方插件

```sh
cd <源码目录>/apps/desktop
pnpm run prepare:packages            # 生成软件包集合 targets/linux-x64/package-set
node <本项目>/scripts/extend-package-set.mjs targets/linux-x64/package-set <本项目>/cache/third-party
pnpm run prepare:dsh                 # 按集合装配运行时 targets/linux-x64/dsh
find targets/linux-x64/dsh -type f -name .gitkeep -size 0 -delete
node <本项目>/scripts/mark-bundled-plugins.mjs targets/linux-x64/dsh <本项目>/cache/third-party
pnpm exec tsx <本项目>/scripts/reseal-runtime.ts targets/linux-x64/dsh <源码目录>
```

- **prepare:packages** 生成软件包集合：一份清单 `desktop-packages.json` 和对应的 tar 包目录。
- **extend-package-set.mjs** 把 `cache/third-party/` 下的插件 tar 包追加进清单，计算每个包的大小和 sha512。已在集合里的包会跳过，所以可以重复运行。
- **prepare:dsh** 按清单把插件安装进运行时目录，并在结束时写下封印清单 `desktop-runtime.json`。本机实测约 50 秒。
- **删除 `.gitkeep`** 的原因见下面“已知问题”。
- **mark-bundled-plugins.mjs** 把三方插件的名字和版本写进运行时里 `@deepseek-ai/dsh` 的 `package.json` 的 `dependencies`。只做这一件事，重复运行不会再改。
- **reseal-runtime.ts** 核对运行时目录与封印清单是否逐文件一致；不一致时按目录的实际内容重新封印。

#### 为什么要登记进安装清单

应用启动时只认两类插件包：官方的可选插件清单（`OPTIONAL_BUNDLES`）里的，和用户自己安装进 profile 的。启动器解析包名时，是沿着 `@deepseek-ai/dsh` 这份清单里的依赖关系去找的；插件页列出的，也是这份清单里的依赖加上 profile 里的依赖。

所以三方插件只是被装进运行时目录是不够的：启动器解析不到它的包名（启用时报 `Cannot find package`），插件页也不列出它。2026-12-18 之前打的包就是这种情况——dshmarket 等四个插件在运行时目录里，但在应用里看不到、用不了。

登记进清单以后，它们在启动器眼里就和官方自带的可选插件一样。但上游的插件页对“安装自带、但不在官方可选清单里”的包仍然不列出（列出条件是：用户安装的、官方的、或者有错误的），所以还需要补丁 `0006` 把“安装自带的”加进列出条件。两处配合，三方插件才会出现在插件页的“已安装插件”里，带一个开关，默认关闭。

### 第 10 到第 12 阶段：构建、打包、自检

```sh
cd <源码目录> && pnpm --filter @deepseek-ai/dsh-desktop run build
cd apps/desktop
pnpm exec electron-builder --config electron-builder.config.mjs --linux --x64 --publish never
node <本项目>/scripts/package-diff.mjs targets/linux-x64/dsh \
  targets/linux-x64/unsigned-artifacts/linux-unpacked/resources/app.asar
pnpm exec tsx scripts/smoke-packaged-runtime.ts --unsigned
```

构建桌面端这一步不能省：electron-builder 只是把 `apps/desktop/lib` 下已经构建好的文件装进包里，改了源码而不重新构建，打出来的还是旧程序。

`package-diff.mjs` 列出运行时目录里有、却没有进包的文件，正常情况下没有任何输出。有输出时，脚本会移除这些文件、重新封印、再打包一次；第二次仍有遗漏才报错。

## 第三方插件

| 插件 | 版本 | 作用 |
| --- | --- | --- |
| `dshmarket` | 1.88.3 | 第三方插件市场 |
| `dsh-better-sidebar` | 0.34.0 | 侧边栏增强 |
| `dsh-free-search` | 1.1.0 | 免费搜索 |
| `dsh-cost-meter` | 1.9.120 | 用量与费用统计 |
| `@nanmicoder/dsh-agent-teams` | 0.1.34 | 子智能体协作：当前会话当队长，把目标拆成任务派给多个子 Agent，每个成员可以指定自己的模型、推理强度、工具边界和角色提示词 |

它们被装进包里，并登记为安装自带的依赖（见上面“为什么要登记进安装清单”），出现在插件页的“已安装插件”里，**默认不启用**，用户在那里打开开关。

清单在 `third-party-plugins.list`，每行四项：名称、版本、下载地址、sha512 校验值。脚本下载后按校验值验证，校验不过就中止。要增减插件，按同样的格式编辑这个文件即可；取校验值的方法：

```sh
curl -sL -o pkg.tgz <下载地址> && echo "sha512-$(openssl dgst -sha512 -binary pkg.tgz | base64 -w0)"
```

三点说明：

- 名称带作用域时（如 `@nanmicoder/dsh-agent-teams`），缓存文件名是 `nanmicoder-dsh-agent-teams-0.1.34.tgz`：去掉 `@`、把 `/` 换成 `-`。软件包集合里的 tar 包都放在同一层目录。
- 升级或删除插件后，缓存目录 `cache/third-party/` 里不在清单上的旧包会被构建脚本自动移走。加入插件时会把该目录下的每个 tar 包都加进去，旧包留着的话同一个插件会出现两个版本。
- 插件自己声明的兼容范围要包含当前的宿主版本（`package.json` 的 `engines.dsh` 或 `dsh.compatibility.dsh`）。不包含的插件，插件管理器当作不兼容，不会在插件页里列出。`dsh-cost-meter` 原来的 1.9.111 声明只到 `0.3.0-rc.1`，在 rc.4 上就看不见，所以升到了不限宿主版本的 1.9.120。

### dsh-agent-teams 的用法

这是社区里最多人用的子智能体插件（GitHub 约 3400 星，npm 累计约 40 万次下载），MIT 许可。上游官方在 `standard` 和 `ptc` 两个智能体预设里也自带一个 `subagent` 工具（`chat` 预设没有），它可以按次给子 Agent 指定模型；这个插件在它之上加了三样东西：

- **先审后跑**：默认先生成成员阵容和任务依赖图，在面板里微调模型和任务、点“确认并启动团队”之后才真正派工。
- **依赖自动调度、成员直连**：前置任务完成自动解锁下一步，成员之间可以直接互发消息。
- **按角色分配模型和工具**：队长可以给每个成员指定模型和推理强度；也可以预先定义命名团队模板，每个成员写死模型、推理强度、角色提示词和工具策略，用 `/agent-teams <目标> --profile <模板名>` 调用。

启用方法：插件页的“已安装”里找到“智能体团队 (AgentTeams)”，打开开关，按提示重启应用（如果有的话）。之后在对话里输入 `/agent-teams <目标>`，或直接说“用 AgentTeams 做……”。命名团队模板（`profiles`）和工具策略（`toolPolicies`）是这个插件的配置项，写在它所在的配置层里，字段含义见上游的 [使用指南](https://github.com/NanmiCoder/dsh-agent-teams/blob/main/docs/usage.md)。它声明支持的宿主范围是 `>=0.1.2-alpha.2`，`0.3.0` 一线在上游的兼容清单里属于预览轨道。

加入前做过检查：包的 sha512 与 npm 镜像公布的完整性值一致；宿主端代码只引用 Node 内置模块和官方的几个核心包，没有联网、子进程或动态执行；没有安装脚本；界面端的请求都发往本机后台服务。

## 产物

`dist/deepseek-harness-<版本>-linux-x86_64-unsigned.AppImage`。文件名里的 `unsigned` 表示这是本地未签名构建：没有自动更新源，也没有强制更新策略，属于内部或本地分发的质量，不是正式发布件。

AppImage 使用上游内置的静态运行时，不依赖系统的 FUSE 库，双击即可运行。

## 已知问题

### 换了新包，运行起来还是旧界面

应用有单实例限制：同一用户数据目录下只允许一个实例。旧实例还在运行时启动新包，新进程只会把旧窗口拉到前面，然后自己退出，你看到的仍是旧版。

关闭窗口在 Linux 上只是隐藏，进程还在。换包前先从托盘菜单选“退出 DeepSeek Harness”，确认进程结束后再启动新包。

### 不要把 Computer Use 加进 Linux 的默认插件

`@deepseek-ai/dsh-cua-bundle` 只支持 macOS 和 Windows。把它加进默认列表后，Linux 上装配运行时会失败：

```
UnsupportedBundlePlatformError: Bundle supports Host platforms darwin, win32; the DSH Host is running linux
```

补丁 `0002` 的默认列表里没有它。

### Linux 上的电脑操作（Computer Use）驱动

补丁 `0005` 把官方的 Linux 电脑操作驱动 `@deepseek-ai/dsh-experimental-computer-use-cua-driver-native` 并入了软件包集合。它是上游仓库里的一个实验性包，上游没有把它编进任何发行版；并入以后它出现在插件页的“更多”里，带“实验”标记，**默认不启用**，由用户自己打开。启用后智能体多出一组 `cua_driver_native__` 开头的工具，可以查看和操作桌面窗口。

使用条件和限制：

- 只支持 X11，需要系统里有 `libX11`、`libXi`、`libxkbcommon`。Wayland 下的表现没有验证。
- 它的原生库要求 glibc 2.30，**UOS V20（glibc 2.28）上加载不了**；Debian 11 及以上的系统可用。不开这个插件就不影响别的功能。
- Linux 上没有系统级的授权弹窗：打开插件就是唯一的开关，打开后模型即可控制鼠标键盘，没有任何按应用的确认。
- 原生代码和后台服务跑在同一个进程里，原生部分崩溃会连带后台服务退出（上游 README 的说明）。

驱动加载时做过一次系统调用跟踪：加载它的进程只连本机的 X 服务和本地套接字，没有连任何互联网地址；断网重跑它的自检也通过。它会连到当前登录会话的 AT-SPI 辅助功能总线去读界面结构，所以它看到的不只是 X 显示，而是当前会话里各个应用的无障碍树。

### 运行时封印与占位文件

`prepare:dsh` 结束时会给运行时目录写一份封印清单 `desktop-runtime.json`，记录每个文件的大小、哈希和可执行位。之后有两处校验，都要求逐文件一致，否则报：

```
desktop runtime: integrity verification failed
desktop runtime: ASAR integrity verification failed
```

| 校验 | 在哪里 | 比对的是什么 |
| --- | --- | --- |
| 第一处 | electron-builder 打包之后 | 磁盘上的运行时目录与封印清单 |
| 第二处 | 打包后自检 | 包里的文件与封印清单 |

实际遇到过的是第二处不过：`electron-builder` 不会把空的 `.gitkeep` 占位文件打进包，而第三方插件 `dshmarket` 自带的嵌套依赖 `undici` 里恰好有一个这样的文件。磁盘上有、清单里有、包里没有，自检就失败。

脚本分两步处理：

1. 装配运行时之后，先把空的 `.gitkeep` 从运行时目录去掉，再核对封印。
2. 打包之后用 `package-diff.mjs` 实际比对一遍。发现遗漏就移除这些文件、重新封印、重新打包，再比一次。

第一处校验不过时，`reseal-runtime.ts` 会按目录的实际内容重新封印。这是本地构建的处理方式；正式发布不应跳过这一步，而应查清差异来源。

### 改了 `apps/desktop` 之外的源码

quick 模式只重新构建桌面端。改了其他包（例如 `packages/` 下的插件）后要用 full 模式，让官方一键构建重新打本地包。补丁 `0004` 改的是 `packages/` 下的 office-kit 和应用配置，补丁 `0005` 改的是 `packages/` 下的几个包、`apps/cli` 和锁文件，补丁 `0006` 改的是 `packages/` 下的插件页，都属于这种情况。内存充裕的机器（8 核、16 GB）上 full 模式约 10 分钟；内存紧的机器见下一节。

### 内存小的机器上，构建把系统拖进交换空间

官方一键构建默认按 CPU 数并行跑构建步骤，其中“全仓库类型检查”一步单个进程就要好几 GB。2026-12-18 构建时这台 4 核的机器只认到 8 GB 内存（同一天重启以后是 16 GB），桌面上其它程序又占着一部分内存和交换空间，两个类型检查并行时可用内存被压到 200 MB 以下，整机开始大量交换，两次都被看门狗中止。

两个上游自带的开关可以缓解，构建时设成环境变量即可：

```sh
DSH_GATE_CONCURRENCY=1 DSH_NODE_MAX_OLD_SPACE=4096 scripts/build-all.sh
```

| 变量 | 含义 |
| --- | --- |
| `DSH_GATE_CONCURRENCY` | 上游的构建并行度。`1` 让各步骤不并行，最耗内存的两个类型检查不再重叠 |
| `DSH_NODE_MAX_OLD_SPACE` | 本项目脚本设置的 Node 堆上限（MB），默认 `8192`。调低以后进程会更早回收内存，而不是一路涨到把系统拖进交换空间 |

2026-12-18 的实测：不限制时可用内存最低 173 MB、交换用到 6.2 GB，两次都被看门狗中止；按上面的设置，三次完整构建都通过，可用内存最低 1.3 GB，每次 33～40 分钟（并行时约 10 分钟）。

想在内存真的见底时自动停下构建，用 `scripts/build-watchdog.sh` 代替 `scripts/build-all.sh`，环境变量照上面设置：

```sh
DSH_GATE_CONCURRENCY=1 DSH_NODE_MAX_OLD_SPACE=4096 scripts/build-watchdog.sh "" 200 7000
```

三个参数依次是日志文件（留空时写到 `cache/build-<日期时间>.log`）、可用内存下限（MB）、交换占用上限（MB）。它每 5 秒看一次内存，两个条件同时成立才中止构建，结束时的退出码与构建本身一致；每分钟的内存记录写在日志同名加 `.watch` 的文件里。
