# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓）

> 架构：板仓集中构建；**每内核 workflow = 引导链 + 本版本内核 + 全发行版系统镜像直产直发**（v1.17 新拓扑）
> 板级模式（v1.10）：板级文件 commit 在**各组件仓板分支**（`nsy-g68`，裸板ID），master=纯上游零板级；本仓无 overlay
> 引导链（nsy-g68 SPI 引导，`RKDEV_BOOT_MEDIA=spi`）：`spi_uboot -> (boot -> rootfs/android)`，`spi_uboot -> rkdev rescue`（loader 驻 SPI）
> 设计依据：主仓 `总体设计架构.md` v1.20 / `需求.md` v1.20

## 一、文件地图

```
kdev/                          构建体系统一归位（env/ci + 本手册；布局见 README.md）
  ci/                            组件构建脚本（一组件一脚本，clone 板分支即编，零注入）
    uboot.sh                      U-Boot：out/{idbloader.img,uboot.img} + manifest
    tool.sh                       rkdev 刷机工具（Golang arm64 静态，品牌随板分支）：out/rkdev
    rescue.sh                     救援镜像（6.18.y 板分支 + initrd 内嵌 rkdev）：out/nsy-g68-rkdev.img 等
    spi.sh                        SPI loader 整片拼装：out/spi-full.img → /builder/release/spi-full.img
    kernel.sh                     Linux 内核：out/{boot.img,modules.tar.xz,config} + manifest
    android.sh                    Android 内核（仅 boot.img+dtbo.img）：out/{boot.img,dtbo.img} + manifest
    build-rootfs.sh               per-distro 系统镜像组装（matrix 全发行版）→ /builder/release/
  env/board.env                  板级清单（唯一事实源）：板ID/引导介质、版本清单、板级源、rootfs/SPI偏移/发布落位
.github/workflows/             15 个版本 workflow（每版本一条完整链，六 job，无 reusable；v1.20 零注释、每步必具名）
  ophub_6.18.yml                 ★默认版本（RKDEV_DEFAULT_VERSION；救援基线同仓 6.18.y 板分支）
  linux_stable.yml               ┐
  ...（其余 10 linux 内核）      ├ 每个 = 引导链 + 本版本内核 + 全发行版系统镜像（v1.20 文件名主体=name=tag）
  khadas_android14.yml           ┘（3 Android：boot=boot.img+dtbo.img，无 modules 注入）
组件仓板分支（不驻本仓）        17 个：15 内核仓 + rockchip-uboot-mainline + rkdev（分支名=nsy-g68；rockchip-kernel 三版本线为 nsy-g68_develop-6.1/6.6/6.12）
                               板级 dts/defconfig/blobs/品牌/rescue-init 全在分支内（约定见 README.md）
                               master=纯上游零板级 commits（纪律红线）
```

**产物两级（全部集中本仓 Release；发布 = ncipollo/release-action，workflow 雱 gh 调用）**：
- 版本 rolling tag（15 个，覆盖式，= 文件名主体）：`ophub_6.18`、`linux_stable`…`khadas_android14` —— 直接携带成品固件：
  - `spi-full.img`（SPI loader 整片：idbloader + uboot + rescue 合一，`ci/spi.sh` 偏移表拼装）—— spi-full-disk job 直发
  - `nsy-g68_<发行版>.img`（rolling 覆盖）+ `nsy-g68_<发行版>_<时间戳>.img`（快照累积）—— build-image matrix 逐发行版直发
- **无 bundle 归档、无 trim 瘦身**（v1.17：per-job 直发替代 set 组装链；时间戳快照即累积归档）

## 二、版本完整链 job 拓扑（15 个 workflow 同构）

```
loader-spi-uboot ──┐
rescue-rkdev-app ──┼─> rescue-kernel-initrd ──┬─> spi-full-disk ──> ncipollo(tag=版本)
                   │                          │
kernel-boot ──────────────────────────> build-image（matrix 全发行版）──> ncipollo(tag=版本)
```

- **loader-spi-uboot**：`ci/uboot.sh`（主线树板分支）→ artifact `uboot.img`（idbloader+uboot）
- **rescue-rkdev-app**：setup-go + `ci/tool.sh`（品牌随板分支）→ artifact `rkdev-app`（rkdev 二进制）
- **rescue-kernel-initrd**：needs rkdev-app；`ci/rescue.sh`（6.18.y 板分支基线 + initrd 内嵌工具 + tool_sha 记账）→ artifact `rescue-kernel-initrd`
- **spi-full-disk**：needs 三者；download uboot/rescue 工件 → `ci/spi.sh` 按偏移表合一整片 → `/builder/release/spi-full.img` → ncipollo 直发
- **kernel-boot**：`ci/{kernel|android}.sh`（本版本内核仓板分支）→ artifact `boot.img`（boot.img+modules.tar.xz[+dtbo.img]）
- **build-image**：needs kernel-boot；matrix 118 发行版全量 → `ci/build-rootfs.sh`（kdev rootfs 下载 + unrar 实体化 + modules 注入 + rolling/时间戳双落位）→ ncipollo 直发

| 触发 | 行为 |
|---|---|
| push（仅本 workflow `.github/workflows/<版本>.yml`） | 该版本构建定义变更 → 全链重建 |
| repository_dispatch `event_type=<版本|all>`（字段 `_` 分隔、版本点号→划线，如 `ophub_6-18`） | **全量重建**（v1.13）——六 job 全构建；`all` = 15 链全量 |
| workflow_dispatch | **手动全链重建** |

> 板级改动（组件仓板分支 commit+push）不即时触发本仓——`gh api -X POST repos/yifengyou/nsy-g68-plus/dispatches -f event_type=<版本|all>` 联动。
> **无定时器（v1.12 schedule 移除）**：跟随节奏 = `sync-upstream.sh --dispatch` / 手动联动节奏。
> `kdev/` 变更不自动触发（v1.11）；生效 = 任一 dispatch。
> runner 环境（v1.12.2）：`ubuntu-24.04` 钉版本；`TZ=Asia/Shanghai` 时间戳走东八区；ccache 落 `/mnt/ccache` + `-M 2G` 限额。
> 发布 action：`ncipollo/release-action@main`，`allowUpdates+replacesArtifacts+removeArtifacts:false`（rolling tag 资产覆盖式，时间戳快照只增不删）。

## 三、首次冷启动（按序执行）

```bash
# 0. 组件仓建板分支（一次性，17 个；本仓无板级文件，全部在分支内）
#    各内核仓: git checkout -b nsy-g68 master → commit 板级 dts/defconfig（+rkdev-blobs/）→ push
#    rockchip-kernel 三版本线: 基于 develop-6.1/6.6/6.12 各建 nsy-g68_develop-6.1 / nsy-g68_develop-6.6 / nsy-g68_develop-6.12
#    rockchip-uboot-mainline / rockchip-ophub-linux-6.18.y / rkdev: 同法（uboot dts / 救援定制+rkdev-init / rkdev-brand.yaml）
git add -A && git commit -m "构建体系 v1.17：六 job 直产直发拓扑——spi 整片/loader+全发行版直发 ncipollo" && git push
# push 触发：15 个 workflow yml 均变更，各自命中自身 paths → 15 链全启动
gh run list --repo yifengyou/nsy-g68-plus --limit 25     # 数小时后确认全绿
gh release list --repo yifengyou/nsy-g68-plus            # 15 个版本 rolling tag（spi-full.img + 全发行版 img）
```

AOSP 预置 img（Android 版本集引用；一次性上传）：

```bash
gh release create aosp-prebuilt --title "AOSP prebuilt" --notes "固定 img 预置" system.img vendor.img
```

## 四、日常操作

| 场景 | 操作 |
|---|---|
| 给某版本加驱动/改 dts | 在对应组件仓**板分支** commit + push → dispatch `<版本>`；急时 `gh workflow run <版本 workflow>` 全链强制 |
| 改 U-Boot / 救援链 / 品牌文案 | 在 rockchip-uboot-mainline / 6.18.y / rkdev 板分支 commit + push → dispatch `all`（三源全版本共用，15 链跟随） |
| 救援基线 / rkdev 工具升级 | 上游有更新 → `sync-upstream.sh --dispatch` 快进 + rebase + 联动一步到位 |
| 单编某版本 | `gh workflow run <版本 workflow>`（或 Actions 页 Run workflow） |
| 上游跟随 | **用户驱动**（无定时器，v1.12）：`sync-upstream.sh --dispatch` → 各 workflow 全量重建 |
| 改构建脚本/配置 | 改 `kdev/` → 不自动触发（v1.11）；产物级生效 `gh workflow run <版本 workflow>` |
| 改 SPI 偏移表 / 发布落位 | 改 `kdev/env/board.env` `RKDEV_SPI_OFF_*` / `RKDEV_RELEASE_DIR` → 同上生效 |
| 增删版本 | 改 `kdev/env/board.env` RKDEV_VERSIONS + 增删组件仓板分支 与 workflow 文件 |
| 增删发行版 | 改该 workflow build-image matrix include（`set_vendor`/`set_rootfs` 两键）——kdev 仓对应 `*-rootfs` tag 需有资产 |

## 五、跑通后待补齐（骨架探测兜底会标注在 manifest notes）

1. 各内核仓板分支的板级 dts / defconfig（无则上游默认 + notes 标注 default-defconfig / fallback-dtb）
2. SPI 偏移表校准（`RKDEV_SPI_OFF_*`：idb@0 / uboot@0x40000 / rescue@0x1000000 默认值 —— ⏸ 需与 uboot 板分支 rescue 引导偏移实测一致）
3. build-image matrix 的 118 发行版与 kdev 仓 `*-rootfs` tag 资产对齐（缺资产 WARN 跳过不红灯，release 里无对应 img）
4. boot.img/dtbo.img 打包格式（mkbootimg 默认；参考 aiot-3588ied 实战：ext2 + extlinux.conf，mainline U-Boot 标准启动——⏸ 定案后改 ci 脚本）
5. rkdev.img（救援）打包格式（mkbootimg boot.img 格式默认；⏸ 格式可替换）
6. android 版本 boot-only 布局下 dtbo.img 的消费方（当前 build-image matrix 仅 Linux 发行版 rootfs；android 套法 ⏸ 待定）
7. rescue initrd 基底 `RKDEV_RESCUE_ROOTFS`（debian_trixie）资产就绪校准

## 六、判定与排查

- **改了板分支怎么没触发？** 板分支 push 不触发本仓（零跨仓凭证）；dispatch `<版本>` 联动，急时手动 dispatch
- **改了 `kdev/` 怎么没触发？** v1.11 起有意不自动触发；生效 = 任一 dispatch——全量重建（v1.13）
- **rescue 为何随其他版本重建？** 救援是板级基础设施（基线固定 6.18.y 板分支），不随 boot 版本变；6.18.y/rkdev 分支一动 15 链全动（v1.9 定案）
- **patch 冲突**：上游 rebase 板分支时本地解决（sync-upstream 阶段暴露，红灯前移）；漏 rebase 则该版本 workflow 构建旧基线
- **release 里缺某发行版 img？** kdev 仓 `*-rootfs` tag 无该资产（404 → WARN 跳过）或 unrar 解包失败（.rar 原样落位）——run 日志可查
- **release 里 spi-full.img 缺失？** spi-full-disk job 前置失败（rescue/uboot 工件未就绪）或偏移表组件路径错——看 job 日志
- **时间戳快照堆积？** rolling tag 资产只增不删（`removeArtifacts:false`）——定期手动清老时间戳 img，或（后续）恢复归档瘦身脚本 ⏸
- **发布为何不用 gh 了？** v1.16 起发布走 ncipollo/release-action；v1.17 起整链零 gh 调用（rescue 步 GH_TOKEN 仅供脚本内部 gh 拉引用资产）
