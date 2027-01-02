# SKILL.md —— kdev 组件仓构建规程（NSY-G68-Plus / RK3568）

> 本文档是**基于 `/rockchip/kdev` 共享源码仓执行逐一构建动作**的操作规程，**随板仓存放**（本仓 `kdev/SKILL.md`——每块板的仓带自己的 SKILL.md）。
> `/rockchip/kdev` 是**所有板子公用的组件源码跟踪仓**（里面也有其他板的分支：aiot-3588ied_*、bdy-g98 等）。
> 相关文档：
> - 本仓 `kdev/env/board.env`：板级清单（唯一事实源）
> - 本仓 `kdev/README.md` / `kdev/BUILD.md`：布局说明 / 操作手册
> - `/rockchip/kdev/仓库信息.md`：共享源码仓目录快照（`gen-repo-info.py` 生成），查仓查分支先看它

## 一、目录与对应规则（刚性）

### 1.1 目录约定

`/rockchip/kdev`（实际 `/2T/rockchip/kdev`）下每目录一个跟踪仓，**所有板子共用**：

```
github_rockchip-<组件名>.git            origin = git@github.com:yifengyou/rockchip-<组件名>[.git]
github_rockchip-kernel_develop-<v>.git  origin = yifengyou/rockchip-kernel（一仓三版本线，目录名区分 6.1/6.6/6.12）
```

- 跟踪仓**无 overlay、无 patch**；本板（nsy-g68）板级内容在各组件仓的**板分支**上（见 1.3）
- **共享工作树切换风险**：跟踪仓工作树当前分支可能停在别的板（aiot-3588ied_*、bdy-g98…）——动手前先 `git branch --show-current` 核实，再切本板分支
- `edk2` 与 `uboot`（vendor 树）为备选仓，当前本板 workflow 不消费

### 1.2 workflow ↔ 目录 对应表（本板 15 内核源 + board.env 三源）

| workflow / 源 | 引用仓（origin） | kdev 目录 | 构建脚本 |
|---|---|---|---|
| armbian_6.6 | rockchip-armbian-kernel | github_rockchip-armbian-kernel.git | ci/kernel.sh |
| linux_stable | rockchip-linux-stable | github_rockchip-linux-stable.git | ci/kernel.sh |
| openanolis_6.6 | rockchip-openanolis | github_rockchip-openanolis.git | ci/kernel.sh |
| opencloudos_6.6 | rockchip-opencloudos | github_rockchip-opencloudos.git | ci/kernel.sh |
| openeuler_6.6 | rockchip-openeuler | github_rockchip-openeuler.git | ci/kernel.sh |
| ophub_6.1 / 6.6 / 6.12 / 6.18 | rockchip-ophub-linux-<v>.y | github_rockchip-ophub-linux-<v>.y.git | ci/kernel.sh |
| khadas_android12/13/14 | rockchip-khadas-android<v> | github_rockchip-khadas-android<v>.git | ci/android.sh |
| rockchip_6.1 / 6.6 / 6.12 | rockchip-kernel（ref nsy-g68_develop-<v>） | github_rockchip-kernel_develop-<v>.git | ci/kernel.sh |
| uboot 源（board.env） | rockchip-uboot-mainline | github_rockchip-uboot-mainline.git | ci/uboot.sh |
| rescue 源（board.env） | rockchip-ophub-linux-6.18.y | github_rockchip-ophub-linux-6.18.y.git | ci/rescue.sh |
| tool 源（board.env） | rkdev | （kdev 下无跟踪目录，本板唯一缺口） | ci/tool.sh |

**任何"该版本用哪个仓/分支"的问题，唯一事实源 = 本仓 `kdev/env/board.env` + 各 workflow yml 的 `ci/*.sh` 调用行；本表只是导航索引。**

### 1.3 板分支命名约定

- 裸板ID：`nsy-g68`（多数仓统一，rockchip-kernel 除外）
- **rockchip-kernel 一仓三版本线**：板分支带版本线后缀 `nsy-g68_develop-6.1` / `nsy-g68_develop-6.6` / `nsy-g68_develop-6.12`（先例：`aiot-3588ied_develop-6.1`）
- **板分支内容**（树内约定，脚本按路径探测）：

| 内容 | 路径 | 消费 |
|---|---|---|
| 板级 dts | `arch/arm64/boot/dts/rockchip/`（ophub 树为 `dts/product/`） | kernel.sh/android.sh 探测 `rk3568-nsy-g68-plus.dtb` |
| defconfig | `arch/arm64/configs/rkdev_nsy-g68_defconfig`（android 加 `_android` 后缀） | 同上 |
| 板级固件 blobs | 分支根 `rkdev-blobs/` → 打包进 modules `lib/firmware/rkdev-board/` | kernel.sh |
| U-Boot dts/defconfig | `arch/arm/dts/` / `configs/rkdev_nsy-g68_uboot_defconfig` | uboot.sh |
| 救援定制 | 6.18.y 板分支：`rkdev_rescue_defconfig` + 分支根 `rkdev-init` | rescue.sh |
| 品牌文案 | rkdev 仓分支根 `rkdev-brand.yaml` | tool.sh |

**master = 纯上游零板级 commits（纪律红线）**；缺失时脚本探测兜底并在 manifest notes 记录（`fallback-defconfig` / `fallback-dtb` / `no-board-blobs` 等）。

### 1.4 dispatch 联动

版本名点号→划线：`rockchip_6.1` → `event_type=rockchip_6-1`（全量：`all`）：

```bash
gh api -X POST repos/yifengyou/nsy-g68-plus/dispatches -f event_type=<版本|all>
```

注意：本机 gh token 是受限 PAT，写 API（dispatch）会 403——需在板仓有写权限的环境执行，或让用户在 GitHub 网页手动 Run workflow。

### 1.5 引导布局与产物拓扑（三情况；RKDEV_BOOT_MEDIA 的展开）

boot 介质 × 系统（boot/rootfs）介质组合出三种布局，决定产物打包形态：

**情况一：emmc 引导，boot/rootfs 也在 emmc（全 emmc 链）**

```
emmc_uboot（emmc）→ boot（emmc）→ rootfs（emmc）
                └→ rkdev rescue（emmc）
```
产物**单包**：`uboot.img` + `boot.img` + `rkdev.img` + `rootfs.img`，配合 RKDevTool_Release_v3.15 + parameter.txt（分区表）+ miniloader.bin 打包 → **`主板型号_内核版本_发行版代号_发布日期.gzip`**

**情况二：spi 引导，boot/rootfs 在其他存储（emmc/nvme/sata/usb）**

```
spi_uboot（spi）→ boot（外置）→ rootfs（外置）
              └→ rkdev rescue（spi）
```
产物**双包**：
- **a（刷 spi）**：`uboot.img` + `rkdev.img`（kernel+initrd）打包成完整 spi 固件（**带分区表**）→ **`主板型号_内核版本_发行版代号_发布版本_spi_loader.gzip`**
- **b（刷其他存储）**：`boot.img` + `rootfs.img`，配合 RKDevTool_Release_v3.15 + parameter.txt + miniloader.bin 打包 → **`主板型号_内核版本_发行版代号_发布日期.gzip`**

**情况三：emmc 引导，boot/rootfs 在其他存储（nvme/sata/usb）**

```
emmc_uboot（emmc）→ boot（外置）→ rootfs（外置）
                └→ rkdev rescue（emmc）
```
产物**双包**：与情况二同构，仅 loader 固件刷 emmc：
- **a（刷 emmc）**：`uboot.img` + `rkdev.img` 合一 emmc 固件（带分区表）→ **`主板型号_内核版本_发行版代号_发布版本_emmc_loader.gzip`**
- **b（刷外置存储）**：同情况二 b

**要点**：
- rkdev.img（救援）驻留**引导介质**（与 uboot 同侧）：情况一在 emmc 包内、情况二/三在 loader 整片固件内
- loader 整片固件 = uboot.img + rkdev.img **带分区表**合一（情况二/三产物a）——区别于旧 `spi-full.img` 偏移拼装（无分区表）⏸ 现有 ci/spi.sh 待按此改造
- 件清单四件：`uboot.img`（loader）、`boot.img`（内核+dtb）、`rkdev.img`（救援 kernel+initrd）、`rootfs.img`（发行版系统）


## 二、本地构建流程（逐一构建动作模板）

每版本六步（对应板仓 workflow 六 job）；本地构建时**工作目录 = 对应 kdev 跟踪仓目录**，按需切到本板分支：

```bash
cd /rockchip/kdev/github_rockchip-<组件>.git
git branch --show-current                 # 核实现状（共享仓可能停在别的板的分支）
git fetch origin --prune                  # 同步远端
git checkout -B nsy-g68 origin/<上游版本分支>   # 首次：从上游版本分支建本板分支
# ↑ rockchip-kernel 用 nsy-g68_develop-<v> ← origin/develop-<v>
git checkout nsy-g68                      # 之后：直接切板分支
```

### 2.1 U-Boot（loader-spi-uboot）

```bash
# 依赖：gcc-aarch64-linux-gnu bison flex bc libssl-dev python3-dev python3-pyelftools swig u-boot-tools
make ARCH=arm CROSS_COMPILE=aarch64-linux-gnu- rkdev_nsy-g68_uboot_defconfig  # 缺则用 evb-rk3568_defconfig
make ARCH=arm CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) all
# 产物探测（按 uboot.sh 优先级）：树根 idbloader.img/uboot.img → mkimage -T rksd 打包 SPL → u-boot-dtb.bin
```

### 2.2 内核（kernel-boot；Linux）

```bash
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- rkdev_nsy-g68_defconfig  # 缺则 defconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image dtbs modules
# dtb 探测：dts/product/ → dts/rockchip/ → 全树找 rk3568-nsy-g68-plus.dtb；兜底任一 rk3568*.dtb
make INSTALL_MOD_PATH=<tmp> modules_install     # + rkdev-blobs/ → lib/firmware/rkdev-board/
# boot.img：mkbootimg --kernel Image.gz --dtb <dtb> --pagesize 4096
```

### 2.3 Android 内核（khadas 三仓）

同 2.2 但仅 `Image dtbs`（无 modules），defconfig 用 `rkdev_nsy-g68_android_defconfig`，产物 boot.img + dtbo.img（`mkbootimg --second` 权宜法）。

### 2.4 救援（rescue-kernel-initrd）

基线固定 `rockchip-ophub-linux-6.18.y` 板分支（`rkdev_rescue_defconfig` + `rkdev-init`）；initrd = kdev rootfs（debian_trixie）解包基底 + 注入 rkdev 二进制 + `/init`；打包 `mkbootimg --kernel Image.gz --dtb <dtb> --ramdisk initrd.cpio.gz`。

### 2.5 loader 整片 / 打包（spi-full-disk；按 1.5 布局）

```bash
# 旧法（board.env RKDEV_SPI_OFF_* 偏移拼装，无分区表——⏸ 待按 1.5 改造为带分区表整片）：
# idbloader@0x0, uboot@0x40000, rescue@0x1000000 —— truncate 总长后三段 seek+write
# 目标法（1.5 情况二/三产物a）：uboot.img + rkdev.img 合一带分区表 loader 整片
#   → 主板型号_内核版本_发行版代号_发布版本_{spi,emmc}_loader.gzip
```

### 2.6 rootfs 组装与发布打包（build-image；118 发行版 matrix）

`kdev` 仓 `<vendor>-rootfs` tag 拉 `.rar` → unrar 出 `.img` → loop 挂载注入 modules → rolling + 时间戳双落位。缺资产 WARN 跳过不红灯。

**发布打包**（1.5 各情况的最终交付形态）：按布局单包/双包，件清单 `uboot.img`/`boot.img`/`rkdev.img`/`rootfs.img` + `RKDevTool_Release_v3.15` + `parameter.txt` + `miniloader.bin`，命名 `主板型号_内核版本_发行版代号_发布日期.gzip`（loader 包为 `..._发布版本_{spi,emmc}_loader.gzip`）——⏸ 现有直发 release 的方式待按此改造。

## 三、构建前检查清单（每次构建动作前过一遍）

> **硬条件（v1.21）：所有构建必须在容器中完成**。容器定义 = 本仓 `kdev/docker/`（`Dockerfile` + `build.sh` + `enter-rockchip`）；容器内缺的包一律**改 Dockerfile 引入**后重建镜像，禁止绕过容器直接在宿主机构建（保证通用/可移植）。容器内路径与宿主一致（挂载 /rockchip、/2T、/dev，privileged）。


1. `git branch --show-current` + `git fetch origin --prune`——共享仓可能停在别的板的分支，先核实再切本板分支；板分支存在性与最新性以远端为准（`仓库信息.md` 是快照，可能滞后）
2. **板分支不存在 ≠ 失败**：骨架状态，从上游版本分支建之（1.3），缺板级内容时走探测兜底并记 notes
3. 目标产物路径与 board.env 一致（`RKDEV_RELEASE_DIR=/builder/release`、`RKDEV_SPI_OFF_*`）
4. 本地磁盘：内核仓全量 ~2-4 GB ×15、rootfs .img 数 GB——落 `/2T` 勿塞根盘；ccache 若用则 `CCACHE_DIR` 指数据盘
5. 网络坑见"五"

## 四、产物与验证

| 产物 | 来源 | 验证要点 |
|---|---|---|
| idbloader.img / uboot.img | 2.1 | `file` 确认格式；mkimage 打包的 SPL 头部 magic |
| boot.img (+dtbo.img) | 2.2/2.3 | `mkbootimg` 退出码；无 mkbootimg 时 fallback 落 `Image.gz`+dtb 并记 notes |
| modules.tar.xz | 2.2 | tar 列表含 `lib/modules/<ver>`；rkdev-blobs 在 `lib/firmware/rkdev-board/` |
| nsy-g68-rkdev.img (rescue) | 2.4 | initrd 内 `/init` 可执行、`/usr/bin/rkdev` 存在 |
| spi-full.img | 2.5 | sha256；三段偏移与 uboot 引导配置一致 |
| <发行版>.img | 2.6 | 挂载验证 modules 注入成功（openwrt/squashfs 布局会 WARN 跳过） |

构建完成后把产物 sha256 与 manifest（脚本生成的 `out/manifest.txt`）一并交付/归档。

## 五、本机环境坑（试过才知道）

| 坑 | 规避 |
|---|---|
| `~/.gitconfig` 把 github.com 重写到 `gh.acmsz.top` 代理，clone 大仓常 429/断流 | 已有跟踪目录的仓直接本地用；要新拉源用 tarball API `curl -L https://api.github.com/repos/<repo>/tarball/<ref>`；`git ls-remote` 走 HTTP/1.1 可用 |
| hermes 终端 python3 是沙箱 venv（无 yaml/pip） | 用 `/usr/bin/python3`；装包 `/usr/bin/python3 -m pip --break-system-packages` |
| gh CLI token 受限（写 API 403） | dispatch/push 类操作需确认权限或让用户执行 |
| 内核全量编译耗时 | `-j$(nproc)`；ccache 限 2G 落数据盘 |

## 六、仓库信息.md 维护（共享目录工具）

`/rockchip/kdev` 下的 `仓库信息.md`（快照）与 `gen-repo-info.py`（生成器，无第三方依赖）属**共享目录工具**，不随板仓走。何时重跑：目录重命名、remote 增删、新仓加入、分支结构变化（建/删板分支）后：

```bash
cd /rockchip/kdev && /usr/bin/python3 gen-repo-info.py
```

生成内容：总览表（目录/origin/upstream/HEAD/分支计数）+ 每仓明细（本地分支、origin 分支、upstream 分支、其他 remote 分支；日期/sha/提交说明）。

## 七、相关路径速查

```
/rockchip/nsy-g68-plus.git/              本板仓（构建编排 + 本规程；实际 /2T/rockchip/nsy-g68-plus.git）
  .github/workflows/*.yml                15 个版本 workflow
  kdev/SKILL.md                          ★ 本规程（随板仓存放）
  kdev/README.md / BUILD.md              布局说明 / 操作手册
  kdev/docker/                           ★ 构建容器（硬条件：所有构建在容器中）
    Dockerfile / build.sh / enter-rockchip / pip.conf
  kdev/ci/*.sh                           七个组件构建脚本
  kdev/env/board.env                     板级清单（唯一事实源）
  docs/                                  刷机与适配记录（SUMMARY.md 索引）
/rockchip/kdev/                          共享组件源码跟踪仓（所有板子公用）
  仓库信息.md / gen-repo-info.py         目录快照 + 生成器
```

## 八、构建容器操作（kdev/docker）

| 场景 | 命令 |
|---|---|
| 首次构建镜像 | `cd /rockchip/nsy-g68-plus.git/kdev/docker && ./build.sh`（= `docker build -t ubuntu2204:latest .`） |
| 进入容器（交互） | `./enter-rockchip`（不存在则自动创建 `kdev-ubuntu2204`，privileged + /dev + /rockchip /2T 挂载） |
| 容器内执行构建（脚本式） | `docker exec -u root kdev-ubuntu2204 bash -c '<命令>'`（非交互批量执行用） |
| 容器缺包 | **改 Dockerfile 加包 → `./build.sh` 重建镜像 → 重建容器**（禁止宿主直装绕过） |

容器要点：Ubuntu 22.04、交叉链 aarch64/armhf、u-boot-tools、device-tree-compiler、python2/3、qemu-user-static、大量 fs 工具；用户 `builder`（sudo 免密）/root 可用；挂载后路径与宿主一致（`/rockchip/...` 容器内外同路径）。
