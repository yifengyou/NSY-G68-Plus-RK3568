# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓，v1.12.1 归位 kdev/）

> 架构：板仓集中构建；**每内核 workflow = 该版本完整固件链**（v1.10：uboot+rkdev+rescue+boot+rootfs 全内联，产物=版本完整集）
> 板级模式（v1.10）：板级文件 commit 在**各组件仓板分支**（`nsy-g68`，裸板ID），master=纯上游零板级；本仓无 overlay
> 引导链（nsy-g68 SPI 引导，`RKDEV_BOOT_MEDIA=spi`）：`spi_uboot -> (boot -> rootfs/android)`，`spi_uboot -> rkdev rescue`（按键/命令跳入；loader 驻 SPI）
> 设计依据：主仓 `总体设计架构.md` v1.12.1 / `需求.md` v1.12.1

## 一、文件地图

```
kdev/                          构建体系统一归位（bin/ci/env/conf 四分 + 本手册；布局见 README.md）
  bin/                           运维/判定脚本（workflow 直接调用）
    bundle-changed.sh              set 的跟随变化判定（per-version）
    trim-auto-releases.sh          per-version 跟随归档瘦身（保留 RKDEV_ARCHIVE_KEEP 份）
  ci/                            组件构建脚本（一组件一脚本，v1.10 无注入逻辑：clone 板分支即编）
    uboot.sh  tool.sh  kernel.sh  android.sh
    rescue.sh  rootfs.sh  set.sh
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

**产物两级（全部集中本仓 Release）**：
- 版本 rolling tag（16 个，覆盖式，先传新再清旧）：`ophub-6.18`、`linux-stable`…`khadas-android14` —— **每个 tag = 该版本完整固件集**
- 不可变归档（每版本一个系列）：`nsy-g68-{版本}-bundle-v<日期>-<sha7>`；跟随快照（trigger=repository_dispatch）每版本保留最近 `RKDEV_ARCHIVE_KEEP=4` 份，手动归档不清理

## 二、版本完整链 job 拓扑（16 个 workflow 同构）

```
uboot(主线树)  ─┐
rkdev(刷机工具) ─┼─> rescue（needs: rkdev；救援内核基线固定 6.18.y + initrd 内嵌 rkdev 工具）
boot(本版本内核) ┤
rootfs(引用)    ┤      linux: kdev 各发行版 URL+sha256；android: 本仓 aosp-prebuilt 引用
                └────> set（needs 全部）：fresh 优先 + carry-forward → rolling tag + 不可变归档
```

- **fresh**：本 run 各 job 构建产物（同 run artifact 传递）
- **carry-forward**：跟随触发中 detect 跳过的组件，set 从本版本 rolling tag 前次资产补齐 —— **版本集永远完整，不会半新半旧**

| 触发 | 行为 |
|---|---|
| push（仅本 workflow `.github/workflows/rockchip-<版本>.yml`） | 该版本构建定义变更 → 全链重建 + 归档新快照 |
| repository_dispatch `event_type=<版本|all>`（tag 点号→划线，如 `ophub-6-18`） | **跟随式（幂等）**：各 job detect 组件仓**板分支** sha（rebase / 板级 commit 均变 sha）——未变即 skip（set carry-forward 补齐）、bundle-changed 全未变不归档；sha 变即真重建。`all` = 16 链幂等跟随 |
| workflow_dispatch | **手动全链重建 + 归档新快照**（`kdev/` 脚本变更产物级生效入口） |

> 板级改动（组件仓板分支 commit+push）不即时触发本仓——`gh api -X POST repos/yifengyou/nsy-g68-plus/dispatches -f event_type=<版本|all>` 联动，sha 变即重建。
> **无定时器（v1.12 schedule 移除）**：跟随节奏 = `sync-upstream.sh --dispatch` / 手动联动节奏，无"最多延迟一周"兜底。
> `kdev/` 变更不自动触发（v1.11）；产物级生效须 `gh workflow run <版本 workflow>`——dispatch 跟随式在组件 sha 未变时只 carry 旧产物、不重建。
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

## 四、日常操作

| 场景 | 操作 |
|---|---|
| 给某版本加驱动/改 dts | 在对应组件仓**板分支** commit + push → dispatch `<版本>`（sha 变即重建）；急时 `gh workflow run <版本 workflow>` 全链强制 |
| 改 U-Boot / 救援链 / 品牌文案 | 在 rockchip-uboot-mainline / 6.18.y / rkdev 板分支 commit + push → dispatch `all`（三源全版本共用，16 链跟随） |
| 救援基线 / rkdev 工具升级 | 上游有更新 → `sync-upstream.sh --dispatch` 快进 + rebase + 联动一步到位 |
| 单编某版本 | `gh workflow run <版本 workflow>`（或 Actions 页 Run workflow） |
| 上游跟随 | **用户驱动**（无定时器，v1.12）：`sync-upstream.sh --dispatch` 后各 workflow detect 板分支 sha；未变 skip 零归档，set carry-forward 补齐 |
| 改构建脚本/配置 | 改 `kdev/` → 不自动触发（v1.11）；产物级生效 `gh workflow run <版本 workflow>` |
| 改引导介质 | 改 `kdev/env/board.env` `RKDEV_BOOT_MEDIA`（spi/emmc）+ `partition.yaml` 分区表 → 同上 `gh workflow run` 生效 |
| 增删版本 | 改 `kdev/env/board.env` RKDEV_VERSIONS + 增删组件仓板分支 与 workflow 文件 |

## 五、跑通后待补齐（骨架探测兜底会标注在 manifest notes）

1. 各内核仓板分支的板级 dts / defconfig（无则上游默认 + notes 标注 default-defconfig / fallback-dtb）
2. `kdev/conf/partition.yaml` 分区大小占位值校准
3. `flash.sh` 刷写命令（rkdev 功能清单定案后启用，当前为注释模板）
4. boot.img/dtbo.img 打包格式（mkbootimg 默认；参考 aiot-3588ied 实战：ext2 + extlinux.conf，mainline U-Boot 标准启动——⏸ 定案后改 ci 脚本）
5. `RKDEV_ROOTFS_DISTROS` 发行版清单初值（kdev 各 vendor-rootfs tag 就绪后校准）
6. SPI 镜像拼装格式（idbloader+uboot 合并整片镜像，⏸ 定案后启用；当前 flash.sh 按两文件写 SPI）

## 六、判定与排查

- **为何这次没重建？** repository_dispatch 跟随且板分支 sha 未变 → detect `skip=true`（日志可见）——省额度不省新鲜度
- **改了板分支怎么没触发？** 板分支 push 不触发本仓（零跨仓凭证）；dispatch `<版本>` 联动，急时手动 dispatch
- **改了 `kdev/` 怎么没触发？** v1.11 起有意不自动触发；产物级生效 `gh workflow run <版本 workflow>`（dispatch 跟随式在 sha 未变时只 carry 旧产物）
- **carry-forward 是什么？** 跟随触发跳过的组件从本版本 rolling tag 前次资产补齐；set 日志可见 `set/{dir}: carry-forward（前次版本集）`
- **rescue 为何随其他版本重建？** 救援是板级基础设施（基线固定 6.18.y 板分支），不随 boot 版本变；6.18.y/rkdev 分支一动 16 链全动（v1.9 定案）
- **patch 冲突**：上游 rebase 板分支时本地解决（sync-upstream 阶段暴露，红灯前移）；漏 rebase 则该版本 workflow 构建旧基线，detect sha 已变会如实重建
- **版本集里缺某组件**：manifest.json 的 `missing` 数组如实记录（如 aosp-prebuilt 未上传）
- **版本台账**：`gh release download <版本tag> -p set_manifest.json`——每组件 repo/ref/upstream_sha/tool_sha/outputs sha256/rootfs 引用全在
