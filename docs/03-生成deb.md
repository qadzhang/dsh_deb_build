# 03 生成 deb

脚本是 `scripts/appimage-to-deb.sh`，把一个 AppImage 转成 deb 安装包。`scripts/build-all.sh` 会在构建 AppImage 之后自动调用它。

## 原理

1. 用 AppImage 自带的运行时把它解压（等同于 `--appimage-extract`），得到一棵目录树。
2. 把这棵树**原样**放到软件包的 `/opt/deepseek-harness/` 下，不修改任何一个文件。
3. 添加系统的接入点：命令、应用菜单项、图标、版权说明。
4. 用 `dpkg-deb` 打包，xz 压缩、级别 1。

因为应用文件没有任何改动，deb 装好后的行为和 AppImage 完全一致，包括启动路径：命令 `/usr/bin/deepseek-harness` 指向包内的 `AppRun`，和双击 AppImage 走的是同一个启动脚本。

## 用法

```sh
# 由 build-all.sh 自动调用；也可以单独使用：
scripts/appimage-to-deb.sh dist/deepseek-harness-<版本>-linux-x86_64-unsigned.AppImage
scripts/appimage-to-deb.sh <某个.AppImage> <输出.deb>     # 指定输出路径
```

不指定输出路径时，文件写到当前目录，名称为 `deepseek-harness_<版本>-1_amd64.deb`。版本号取自 AppImage 内嵌菜单项的 `X-AppImage-Version`。整个过程约 20 秒，需要 `dpkg-deb` 和 ImageMagick 的 `convert`。

生成后可以校验：

```sh
scripts/verify-deb.sh dist/deepseek-harness_<版本>-1_amd64.deb dist/deepseek-harness-<版本>-linux-x86_64-unsigned.AppImage
```

它解包 deb，重新解压 AppImage，然后检查五项：文件归属与特殊权限位、`md5sums` 校验清单、`/opt` 下的应用文件与 AppImage 解压结果逐文件一致、命令链接可解析、菜单项存在。耗时约 1 分钟，需要约 3 GB 临时空间。

## 包内容

| 路径 | 内容 |
| --- | --- |
| `/opt/deepseek-harness/` | AppImage 解压后的全部文件：主程序、`resources/`、`AppRun`、内嵌的菜单项和图标等 |
| `/usr/bin/deepseek-harness` | 指向 `/opt/deepseek-harness/AppRun` 的链接 |
| `/usr/share/applications/deepseek-harness.desktop` | 应用菜单项 |
| `/usr/share/icons/hicolor/<尺寸>/apps/deepseek-harness.png` | 16 到 512 像素共 13 个尺寸的图标 |
| `/usr/share/doc/deepseek-harness/copyright` | 版权与许可说明 |
| `DEBIAN/`（安装后不可见） | 控制信息、`md5sums` 校验清单、安装后和卸载后的脚本 |

控制信息里的关键字段：

| 字段 | 值 |
| --- | --- |
| Package | `deepseek-harness` |
| Version | `<应用版本>-1`，例如 `0.3.0-rc.4-1` |
| Architecture | `amd64` |
| Depends | `libc6 (>= 2.28), libgcc-s1 \| libgcc1, libstdc++6` |
| Installed-Size | 约 1.27 GiB（按文件实际大小统计） |

包内全部文件归属 root，没有任何 setuid、setgid 位。安装后的脚本只做一件事：有 `update-desktop-database` 时刷新应用菜单数据库。

安装的菜单项如下，`Exec` 一行由脚本从内嵌菜单项改写而来：

```ini
[Desktop Entry]
Name=DeepSeek Harness
Exec=deepseek-harness %U
Type=Application
Icon=deepseek-harness
StartupWMClass=deepseek-harness
MimeType=x-scheme-handler/dsh;
Categories=Development;
```

`StartupWMClass` 与窗口的类名一致，任务栏才能把运行中的窗口和这个菜单项对应起来。

## 安装、启动、卸载

```sh
# 安装。用 apt 能顺带装上缺少的依赖；dpkg -i 只装这一个包。
sudo apt install ./deepseek-harness_<版本>-1_amd64.deb

# 重新打包以后版本号没变时，apt 会报“已经是最新版”而不安装，要加上 --reinstall。
# 装之前先退出正在运行的实例（托盘菜单里选“退出”）。
sudo apt install --reinstall ./deepseek-harness_<版本>-1_amd64.deb

# 启动：在应用菜单里找 DeepSeek Harness，或者：
deepseek-harness

# 查看已安装的文件和状态
dpkg -L deepseek-harness
dpkg -s deepseek-harness

# 校验安装后的文件是否与包内一致
dpkg -V deepseek-harness

# 卸载
sudo apt remove deepseek-harness
```

在 UOS 桌面上也可以直接双击 deb 文件，用系统自带的安装器安装。

**和 AppImage 不要同时运行**：两者使用同一个用户数据目录，受同一个单实例限制。同时开着时，后启动的只会把先启动的窗口拉到前面。

## 依赖

deb 能运行的系统和 AppImage 相同：界面所用的库（GTK 3、NSS、X11 客户端库等）仍然取自系统，没有打包进来。

`Depends` 只声明了三项任何 glibc 系统都有的基础包。没有把 GTK 等写进去，是为了避免某些系统上包名不同而导致装不上。`libc6 (>= 2.28)` 这一条会在过于老旧的系统上给出明确的提示，而不是启动后莫名退出。

### 为什么不把系统库写进 `Depends`

2026-12-18 专门核对过这件事。把包里的 147 个 ELF 文件逐个看 `NEEDED`：52 个库是包里自带的，真正要取自系统的库名对应 25 个 Debian 软件包——GTK 3 一族（`libgtk-3-0`、`libglib2.0-0`、`libcairo2`、`libpango-1.0-0`、`libatk1.0-0`、`libatk-bridge2.0-0`、`libatspi2.0-0`）、`libnss3` 和 `libnspr4`、`libasound2`、`libcups2`、`libdbus-1-3`、`libgbm1`、`libexpat1`、`libxkbcommon0`、`libudev1`、几个 X11 的库（`libx11-6`、`libxcb1`、`libxext6`、`libxcomposite1`、`libxdamage1`、`libxfixes3`、`libxrandr2`），还有 `zlib1g` 和 `libcrypt1`。

结论是**不写更有利**：

- **正常的桌面系统上这些库本来就在。** 一个完整桌面（`task-desktop`、Xfce 等）的依赖闭包里，上面这些包除了 `libnss3` 和 `libnspr4` 之外全都有；装过 Firefox 或 Chrome 的机器上这两个也有。所以现在的 deb 装上就能用。
- **照着新系统算出来的清单写，在 UOS 上反而装不上。** `libcrypt1` 这个包是 Debian 11 才从 `libc6` 里拆出来的，Debian 10（UOS V20 的底座）上没有这个名字，`libcrypt.so.1` 由 `libc6` 自己提供。把它写进 `Depends`，apt 在 UOS 上会报依赖无法满足。只有内置 Python 的一个模块（`_crypt`）用到这个库，主程序并不需要。
- **写进去的代价**：缺任何一个包，apt 都会拒绝安装；不写的话，只有在确实缺库的机器上启动时才会报“找不到某个 `.so`”，那时按提示装上对应的包即可。
- **社区项目 DSH NEXT 的写法不适用。** 它的 deb 用 electron-builder 的默认模板，`Depends` 里列的是 Electron 按需加载（`dlopen`）的几个库，而不是硬链接依赖；其中 `libgtk-3-0`、`libnss3`、`libgbm1`、`libasound2`、`libatspi2.0-0` 确实需要，`libnotify4`、`libxss1`、`libxtst6`、`libuuid1`、`libsecret-1-0`、`xdg-utils` 缺了只是少一部分功能。它的构建环境是 Ubuntu 24.04（glibc 2.39），和这里面向 UOS 的情况不同。

包名在 Debian 12、Debian 13、Ubuntu 24.04 上都能满足（新的发行版里其中 7 个是由带 `t64` 后缀的包提供的虚拟包名）；在 Debian 10 上用归档镜像的软件包索引核对过，除 `libcrypt1` 外都存在。

如果以后确实要把缺库的机器也照顾到，比较稳妥的做法是只声明核对过的那 24 个硬链接依赖（去掉 `libcrypt1`），而不是照搬别人的清单。

### 在精简系统上启动时报找不到库

最小安装的系统（只装了 GTK 3，没有完整桌面）上常见缺 `libnss3`、`libnspr4`、`libasound2`、`libgbm1`。按启动时报出的 `.so` 名字装上对应的包：

```sh
sudo apt install libnss3 libnspr4 libasound2 libgbm1
```

## 可以修改的地方

都在 `scripts/appimage-to-deb.sh` 的开头：

| 变量 | 默认值 | 含义 |
| --- | --- | --- |
| `NAME` | `deepseek-harness` | 软件包名、命令名、安装目录名 |
| `INSTALL` | `opt/$NAME` | 安装目录 |
| `REVISION` | `1` | 版本号后面的修订号 |
| `MAINTAINER` | `DeepSeek Harness local build <dsh-desktop@localhost>` | 维护者，需要是“姓名 <邮箱>”的格式 |
| `DEPENDS` | `libc6 (>= 2.28), libgcc-s1 \| libgcc1, libstdc++6` | 依赖声明 |
| `ICON_SIZES` | 13 个尺寸 | 生成的图标尺寸 |

## 注意事项

- **体积**：AppImage 约 443 MB，deb 约 396 MB。不要直接提交到 GIT，也不要用 `git add` 加入后推到 GitHub，单文件 100 MB 就会被拒绝。作为 Release 附件发布没有这个问题。
- **真实安装已验证**：在 Debian 12 + XFCE 上用 `apt install` 安装成功，`dpkg -V` 无差异，从命令链接启动正常。早先在另一台电脑上装 deb 后“只有托盘图标、没有窗口”，而同一台电脑上 AppImage 正常，当时没查明；后来查明是那台电脑上的 Dr.Web 在拦截本机连接，与 deb 和安装方式无关，见 [05 验证与常见问题](05-验证与常见问题.md) 的“启动后没有窗口”。
