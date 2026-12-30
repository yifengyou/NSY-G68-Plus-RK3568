# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓，v1.12.1 归位 kdev/）

> 架构：板仓集中构建；**每内核 workflow = 该版本完整固件链**（v1.10：uboot+rkdev+rescue+boot+rootfs 全内联，产物=版本完整集）
> 板级模式（v1.10）：板级文件 commit 在**各组件仓板分支**（`nsy-g68`，裸板ID），master=纯上游零板级；本仓无 overlay
> 引导链（nsy-g68 SPI 引导，`RKDEV_BOOT_MEDIA=spi`）：`spi_uboot -> (boot -> rootfs/android)`，`spi_uboot -> rkdev rescue`（按键/命令跳入；loader 驻 SPI）
> 设计依据：主仓 `总体设计架构.md` v1.16 / `需求.md` v1.16

## 一、文件地图

```
kdev/                          构建体系统一归位（bin/ci/env/conf 四分 + 本手册；布局见 README.md）
  bin/                           运维脚本（workflow 直接调用）
    trim-auto-releases.sh          per-version 跟随归档瘦身（保留 RKDEV_ARCHIVE_KEEP 份）
  ci/                            组件构建脚本（一组件一脚本，v1.10 无注入逻辑：clone 板分支即编）
    uboot.sh  tool.sh  kernel.sh  android.sh
    rescue.sh  rootfs.sh  set.sh  package.sh
  env/board.env                  板级清单（唯一事实源）：板ID/板分支名/引导介质、版本清单 RKDEV_VERSIONS、板级源、rootfs/AOSP、归档策略
  conf/partition.yaml            分区表（set.sh 渲染 parameter.txt + flash.sh，随每版本集发布）
.github/workflows/             16 个版本 workflow（GitHub 固定路径；每版本一条完整链，六 job 内联，无 reusable）
  rockchip-ophub-linux-6.18.yml  ★默认版本（RKDEV_DEFAULT_VERSION；救援基线同仓 6.18.y 板分支）
  rockchip-linux-stable.yml      ┐
  ...（其余 11 linux 内核）        ├ 每个 = 该版本完整集：uboot/rkdev/boot/rootfs/rescue/set
  rockchip-khadas-android14.yml  ┘（3 Android：boot=boot.img+dtbo.img，rootfs=AOSP 预置引用）
组件仓板分支（不驻本仓）        18 个：16 内核仓 + rockchip-uboot-mainline + rkdev（分支名=nsy-g68）
                               板级 dts/defconfig/blobs/品牌/rescue-init 全在分支内（约定见 README.md）
                               master=纯上游零板级 commits（纪律红线）
```

**产物两级（全部集中本仓 Release；发布 = ncipollo/release-action，workflow 零 gh 调用）**：
- 版本 rolling tag（16 个，覆盖式，先传新再清旧）：`ophub-6.18`、`linux-stable`…`khadas-android14` —— 每个 tag = 该版本完整固件集：`set_*` 组件台账 + `dist/` **三情况刷机包**（`板_版本_发行版_日期[_介质_loader].gzip`，v1.16 `ci/package.sh`）
- 不可变归档（每版本一个系列）：`nsy-g68-{版本}-bundle-v<日期>-<sha7>`（组件快照 + manifest refs；dist 成品包不重复归档——refs 可复现，省存储）；跟随快照（trigger=repository_dispatch）每版本保留最近 `RKDEV_ARCHIVE_KEEP=4` 份，手动归档不清理

## 二、版本完整链 job 拓扑（16 个 workflow 同构）

```
uboot(主线树)  ─┐
rkdev(刷机工具) ─┼─> rescue（needs: rkdev；救援内核基线固定 6.18.y + initrd 内嵌 rkdev 工具）
boot(本版本内核) ┤
rootfs(引用)    ┤      linux: kdev 各发行版 URL+sha256；android: 本仓 aosp-prebuilt 引用
                └────> set（needs 全部）：fresh 全量落位 → package 三情况刷机包 → rolling tag + 不可变归档
```

- **fresh**：本 run 各 job 构建产物（同 run artifact 传递）—— 唯一路径（v1.13 起无 carry）
- **按板定制点**（v1.14 起 workflow 零注释）：uboot 供应商树切换直改 uboot build 步字面量（repo/ref + 板分支）；SPI/loader 拼装落 set（⏸ §五.6）
- **发布（v1.16 起 workflow 零 gh 调用）**：set job 尾五步 `package`/`publish`/`release（rolling）`/`release（archive）`/`trim`——ncipollo/release-action 两发（rolling 覆盖式 + bundle-v 归档），retag 走 `git tag -f` + push；组包/瘦身逻辑全在 `ci/package.sh` + `bin/trim-auto-releases.sh`（rootfs/rescue job 的 GH_TOKEN 仅供脚本内部 gh 拉引用资产）

| 触发 | 行为 |
|---|---|
| push（仅本 workflow `.github/workflows/rockchip-<版本>.yml`） | 该版本构建定义变更 → 全链重建 + 归档新快照 |
| repository_dispatch `event_type=<版本|all>`（tag 点号→划线，如 `ophub-6-18`） | **全量重建 + 归档**（v1.13：不再 sha 比对跳过）——六 job 全构建、set 必组装；`all` = 16 链全量 |
| workflow_dispatch | **手动全链重建 + 归档新快照** |

> 板级改动（组件仓板分支 commit+push）不即时触发本仓——`gh api -X POST repos/yifengyou/nsy-g68-plus/dispatches -f event_type=<版本|all>` 联动（v1.13：全量重建+归档）。
> **无定时器（v1.12 schedule 移除）**：跟随节奏 = `sync-upstream.sh --dispatch` / 手动联动节奏，无"最多延迟一周"兜底。
> `kdev/` 变更不自动触发（v1.11）；生效 = 任一 dispatch（`repository_dispatch <版本|all>` / `gh workflow run <版本 workflow>`）——全量重建（v1.13）。
> runner 环境（v1.12.2，参考 aiot-3588ied 实战）：`ubuntu-24.04` 钉版本；`TZ=Asia/Shanghai` 归档命名走东八区；ccache 落 `/mnt/ccache` + `-M 2G` 限额，boot 按版本分桶 / rescue 共享桶（`actions/cache` 持久化，板仓配额 10GB 共享）。

## 三、首次冷启动（按序执行）

```bash
# 0. 组件仓建板分支（一次性，18 个；本仓无板级文件，全部在分支内）
#    各内核仓: git checkout -b nsy-g68 master → commit 板级 dts/defconfig（+rkdev-blobs/）→ push
#    rockchip-uboot-mainline / rockchip-ophub-linux-6.18.y / rkdev: 同法（uboot dts / 救援定制+rkdev-init / rkdev-brand.yaml）
git add -A && git commit -m "构建体系 v1.10：板分支模式——每内核 workflow = 版本完整固件链；构建资产归位 kdev/" && git push
# push 触发：16 个 workflow yml 均为首提交，各自命中自身 paths → 16 链全启动
gh run list --repo yifengyou/nsy-g68-plus --limit 25     # 数小时后确认全绿
gh release list --repo yifengyou/nsy-g68-plus            # 16 个版本 rolling tag + 16 个首归档
```

AOSP 预置 img（Android 版本集引用；一次性上传）：

```bash
gh release create aosp-prebuilt --title "AOSP prebuilt" --notes "固定 img 预置" system.img vendor.img
```

刷机工具资产（三情况刷机包携带；一次性上传 release tag `flash-tools`，⏸ 待传）：

```bash
gh release create flash-tools --title "Flash tools" --notes "RKDevTool + miniloader 固定资产" \
  RKDevTool_Release_v3.15.tar.gz miniloader.bin
```

## 四、日常操作

| 场景 | 操作 |
|---|---|
| 给某版本加驱动/改 dts | 在对应组件仓**板分支** commit + push → dispatch `<版本>`（sha 变即重建）；急时 `gh workflow run <版本 workflow>` 全链强制 |
| 改 U-Boot / 救援链 / 品牌文案 | 在 rockchip-uboot-mainline / 6.18.y / rkdev 板分支 commit + push → dispatch `all`（三源全版本共用，16 链跟随） |
| 救援基线 / rkdev 工具升级 | 上游有更新 → `sync-upstream.sh --dispatch` 快进 + rebase + 联动一步到位 |
| 单编某版本 | `gh workflow run <版本 workflow>`（或 Actions 页 Run workflow） |
| 上游跟随 | **用户驱动**（无定时器，v1.12）：`sync-upstream.sh --dispatch` → 各 workflow 全量重建 + 归档（v1.13） |
| 改构建脚本/配置 | 改 `kdev/` → 不自动触发（v1.11）；产物级生效 `gh workflow run <版本 workflow>` |
| 改引导介质 | 改 `kdev/env/board.env` `RKDEV_BOOT_MEDIA`（spi/emmc）+ `partition.yaml` 分区表 → 同上 `gh workflow run` 生效 |
| 改刷机包模式/工具资产 | 改 `kdev/env/board.env` `RKDEV_FLASH_MODE`（partition=单包/split=loader+系统包）/ `RKDEV_TOOLS_*` → 同上生效；工具资产传 `flash-tools` tag（缺失则降级无工具包） |
| 增删版本 | 改 `kdev/env/board.env` RKDEV_VERSIONS + 增删组件仓板分支 与 workflow 文件 |

## 五、跑通后待补齐（骨架探测兜底会标注在 manifest notes）

1. 各内核仓板分支的板级 dts / defconfig（无则上游默认 + notes 标注 default-defconfig / fallback-dtb）
2. `kdev/conf/partition.yaml` 分区大小占位值校准
3. `flash.sh` 刷写命令（rkdev 功能清单定案后启用，当前为注释模板）
4. boot.img/dtbo.img 打包格式（mkbootimg 默认；参考 aiot-3588ied 实战：ext2 + extlinux.conf，mainline U-Boot 标准启动——⏸ 定案后改 ci 脚本）
5. `RKDEV_ROOTFS_DISTROS` 发行版清单初值（kdev 各 vendor-rootfs tag 就绪后校准）
6. loader 整片固件拼装（uboot.img + rkdev.img(kernel+initrd) 合一整片镜像，spi/emmc 两类——⏸ 偏移表定案；当前 loader 包 = `uboot/` + `rescue/` 双组件入包，flash.sh 按两文件写 SPI）
7. 三情况刷机包 **v1.16 实装**（`ci/package.sh`：partition 单包 / split loader+系统包，`板_版本_发行版_日期[_介质_loader].gzip`；rootfs 按 manifest refs 下载实体化 + sha256 校验 + .rar 解包，工具取 `flash-tools` tag，缺资产/解包失败降级 WARN 入包）——⏸ 余项：loader 整片合一（同上）、RKDevTool/miniloader 资产上传（`flash-tools` tag 待传）、android 套法（无 rootfs refs → 无 dist 包）、分区表按模式重定义（`partition.yaml`，rescue 归宿随引导介质）（模型见主仓 需求.md §6.1）

## 六、判定与排查

- **改了板分支怎么没触发？** 板分支 push 不触发本仓（零跨仓凭证）；dispatch `<版本>` 联动，急时手动 dispatch
- **改了 `kdev/` 怎么没触发？** v1.11 起有意不自动触发；生效 = 任一 dispatch（`repository_dispatch <版本|all>` / `gh workflow run`）——全量重建（v1.13）
- **rescue 为何随其他版本重建？** 救援是板级基础设施（基线固定 6.18.y 板分支），不随 boot 版本变；6.18.y/rkdev 分支一动 16 链全动（v1.9 定案）
- **patch 冲突**：上游 rebase 板分支时本地解决（sync-upstream 阶段暴露，红灯前移）；漏 rebase 则该版本 workflow 构建旧基线
- **版本集里缺某组件**：manifest.json 的 `missing` 数组如实记录（如 aosp-prebuilt 未上传）
- **版本台账**：`gh release download <版本tag> -p set_manifest.json`——每组件 repo/ref/upstream_sha/tool_sha/outputs sha256/rootfs 引用全在
- **dist 包里没工具/rootfs 是 rar？** 工具资产缺失（`flash-tools` tag 未传/404）→ 降级无工具包；unrar 不可用或 .rar 解包失败 → rar 原样入包（WARN 见 run 日志）；android 版本无 rootfs refs → 无 dist 包（⏸ 套法待定）
- **发布为何不用 gh 了？** v1.16 起 workflow 零 gh 调用：rolling/归档两发走 ncipollo/release-action，retag 走 `git tag -f` + push（checkout 持久凭证）；`trim`/`rootfs`/`rescue` 步的 GH_TOKEN 仅供脚本内部 gh（瘦身/拉引用资产）
