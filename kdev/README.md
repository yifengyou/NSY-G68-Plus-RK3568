# kdev/ —— 板仓构建体系统一归位（v1.10）

本目录集中本板仓**全部构建脚本与配置**（`bin/ci/env/conf` 四分，各司其职）。
注意与外部 **yifengyou/kdev 仓**（发行版 rootfs 提供方，见 `env/board.env` 的 `RKDEV_ROOTFS_REPO`）无归属关系，仅共用 "kdev" 命名。

## v1.10 板分支模式（本仓 overlay/ 已退役）

板级文件不再驻本仓，而是直接 commit 在**各组件仓的板分支**（裸板ID，本板为 `nsy-g68`）；组件仓 `master` 保持**纯上游、零板级 commits**（纪律红线，违反则镜像失效）。

- workflow/脚本对每组件 `clone -b <板分支>` 即得全部板级内容，**无任何注入步骤**
- 上游跟随：`sync-upstream.sh` 快进组件仓 master 后 **rebase 板分支**（冲突本地人工解——与旧 overlay patch 修复同级工作量，只是从 CI 红灯驱动变本地预解）
- 触发：板分支变化由 `repository_dispatch` 跟随（`ls-remote` 板分支 sha 对比，未变 skip / set carry）；**无定时器（v1.12）**，跟随节奏 = `sync-upstream.sh --dispatch` / 手动联动；急时 `workflow_dispatch` 全链强制

### 板分支树内约定（脚本探测依据）

| 组件仓 | 板分支内容 | 约定路径 | 消费脚本 |
|---|---|---|---|
| 16 个内核仓（linux×13 / android×3） | 板级 dts | `arch/arm64/boot/dts/rockchip/`（树内原生路径） | `ci/kernel.sh` / `ci/android.sh` |
| | defconfig | `arch/arm64/configs/rkdev_${板ID}_defconfig`（android 为 `..._android_defconfig`） | 同上 |
| | 板级固件 blobs | 分支根 `rkdev-blobs/` → 打包进 modules `lib/firmware/rkdev-board/` | `ci/kernel.sh` |
| rockchip-uboot-mainline | dts / defconfig | `arch/arm/dts/` / `configs/rkdev_${板ID}_uboot_defconfig` | `ci/uboot.sh` |
| rockchip-ophub-linux-6.18.y（救援基线） | 救援 dts / defconfig / init | 原生路径 / `rkdev_rescue_defconfig` / 分支根 `rkdev-init` | `ci/rescue.sh` |
| rkdev | 品牌文案 | 分支根 `rkdev-brand.yaml`（RKDEV_TITLE / RKDEV_TITLE_VAR） | `ci/tool.sh` |

## 目录

| 目录 | 内容 | 被谁调用 |
|---|---|---|
| `bin/` | 运维/判定脚本：`bundle-changed.sh`（set 的跟随变化判定）、`trim-auto-releases.sh`（per-version 跟随归档瘦身） | workflow set job |
| `ci/` | 组件构建脚本（一组件一脚本）：`uboot.sh` `tool.sh` `kernel.sh` `android.sh` `rescue.sh` `rootfs.sh` `set.sh` | workflow 各 build job |
| `env/` | `board.env` 板级清单（**唯一事实源**：板ID/板分支名/引导介质 `RKDEV_BOOT_MEDIA`、版本清单 `RKDEV_VERSIONS`、板级源、rootfs/AOSP、归档策略） | 全部脚本与 workflow |
| `conf/` | `partition.yaml` 分区与引导（`ci/set.sh` 渲染 parameter.txt + flash.sh，随每版本集发布） | `ci/set.sh` |

**约定**：
- 脚本内 `ROOT` 一律解析到**仓库根**（`bin/`、`ci/` 同为两级深度，`../..` 即根）
- 脚本自读 `env/board.env`（`set -a` source）——调用方无需注入环境变量
- workflow 触发（v1.12）：push 仅命中各 workflow 自身 yml；本目录变更**不自动触发**——跟随走 `repository_dispatch`（`<版本|all>`，tag 点号→划线，sha 未变 skip）；**产物级生效**走 `workflow_dispatch`（kdev 脚本变更不改变组件 sha，dispatch 跟随式不会重建产物）
- 换板：改 `env/board.env`（板ID/板分支名/引导介质/版本清单）+ `conf/partition.yaml` + workflow 增删，**并在组件仓建 18 个板分支**（16 内核 + uboot + rkdev；6.18.y 板分支即救援定制载体）
