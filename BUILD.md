# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓）

> 架构：板仓集中构建（组件仓=纯上游镜像，零 workflow）；**每内核 workflow = 该版本完整固件链**（v1.9：uboot+rkdev+rescue+boot+rootfs 全内联，无板级 assemble）
> 引导链：`uboot -> (boot -> rootfs/android)`，`uboot -> rkdev rescue`（按键/命令跳入）
> 设计依据：主仓 `总体设计架构.md` v1.9 / `需求.md` v1.9

## 一、文件地图

```
.github/workflows/            16 个版本 workflow（每版本一条完整链，六 job 内联，无 reusable）
  rockchip-ophub-linux-6.18.yml  ★默认版本（RKDEV_DEFAULT_VERSION；救援基线同仓 6.18.y）
  rockchip-linux-stable.yml      ┐
  ...（其余 11 linux 内核）        ├ 每个 = 该版本完整集：uboot/rkdev/boot/rootfs/rescue/set
  rockchip-khadas-android14.yml  ┘（3 Android：boot=boot.img+dtbo.img，rootfs=AOSP 预置引用）
scripts/                       ci/{tool,rescue,kernel,uboot,android,rootfs,set}.sh
                               + bundle-changed.sh（per-version 判定）+ trim-schedule-releases.sh（per-version 瘦身）
overlay/                       板级代码全集中：{kernel,android,uboot}/{tag}/ + rescue/ + brand/ + blobs/
board.env                      板级清单（唯一事实源）：版本清单 RKDEV_VERSIONS、板级源、rootfs/AOSP、归档策略
partition.yaml                 分区表（set.sh 渲染 parameter.txt + flash.sh，随每版本集发布）
```

**产物两级（全部集中本仓 Release）**：
- 版本 rolling tag（16 个，覆盖式，先传新再清旧）：`ophub-6.18`、`linux-stable`…`khadas-android14` —— **每个 tag = 该版本完整固件集**
- 不可变归档（每版本一个系列）：`nsy-g68-{版本}-bundle-v<日期>-<sha7>`；schedule 快照每版本保留最近 `RKDEV_ARCHIVE_KEEP=4` 份，手动归档不清理

## 二、版本完整链 job 拓扑（16 个 workflow 同构）

```
uboot(主线树)  ─┐
rkdev(刷机工具) ─┼─> rescue（needs: rkdev；救援内核基线固定 6.18.y + initrd 内嵌 rkdev 工具）
boot(本版本内核) ┤
rootfs(引用)    ┤      linux: kdev 各发行版 URL+sha256；android: 本仓 aosp-prebuilt 引用
                └────> set（needs 全部）：fresh 优先 + carry-forward → rolling tag + 不可变归档
```

- **fresh**：本 run 各 job 构建产物（同 run artifact 传递）
- **carry-forward**：schedule 中 detect 跳过的组件，set 从本版本 rolling tag 前次资产补齐 —— **版本集永远完整，不会半新半旧**

| 触发 | 行为 |
|---|---|
| push（board.env / partition.yaml / overlay 命中路径） | 全链重建 + 归档新快照 |
| 周六 20:00 schedule | 各 job detect：上游 sha 未变即 skip；set 组装（skip 部分 carry-forward）+ bundle-changed 全未变则不归档 |
| workflow_dispatch | 全链重建 + 归档新快照 |

> v1.9 无第二 cron：没有跨版本 assemble 在等所有内核，每版本链自洽，20:00 一次到位。

## 三、首次冷启动（按序执行）

```bash
git add -A && git commit -m "构建体系 v1.9：每内核 workflow = 版本完整固件链" && git push
# push 自动触发 16 个版本 workflow（board.env 路径全命中）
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
| 给某版本加驱动/改 dts | 改 `overlay/kernel/{tag}/`（或 `overlay/android/{tag}/`）→ push，该版本 workflow 全链重建并刷新版本集 |
| 改救援链 / U-Boot / 品牌文案 | 改 `overlay/rescue/`、`overlay/uboot/uboot-mainline/`、`overlay/brand/` → push 触发全部 16 个 workflow（板级源全版本共用） |
| 救援基线 / rkdev 工具升级 | 上游 `rockchip-ophub-linux-6.18.y` / `rkdev` 有更新 → 16 个 workflow 各自重建 rescue（ccache 缓解，v1.9 已接受代价） |
| 单编某版本 | `gh workflow run <版本 workflow>`（或 Actions 页 Run workflow） |
| 上游跟随 | **全自动**：周六 20:00 各 workflow detect；未变 skip，set carry-forward 补齐；全未变不归档 |
| 改板级固件 blobs | 改 `overlay/blobs/` → push 触发全部 16 个 workflow |
| 增删版本 | 改 `board.env` RKDEV_VERSIONS + 增删 `overlay/{kernel,android}/{tag}/` 与 workflow 文件 |

## 五、跑通后待补齐（骨架探测兜底会标注在 manifest notes）

1. 各 `overlay/kernel/{tag}/dts/`、`defconfig`（无则上游默认 + notes 标注 no-overlay-dts / default-defconfig）
2. `partition.yaml` 分区大小占位值校准
3. `flash.sh` 刷写命令（rkdev 功能清单定案后启用，当前为注释模板）
4. boot.img/dtbo.img 打包格式（mkbootimg 默认，⏸ 定案后改 ci 脚本）
5. `RKDEV_ROOTFS_DISTROS` 发行版清单初值（kdev 各 vendor-rootfs tag 就绪后校准）

## 六、判定与排查

- **为何这次没重建？** schedule 且上游 sha 未变 → detect `skip=true`（日志可见）——省额度不省新鲜度
- **carry-forward 是什么？** schedule 跳过的组件从本版本 rolling tag 前次资产补齐；set 日志可见 `set/{dir}: carry-forward（前次版本集）`
- **rescue 为何随其他版本重建？** 救援是板级基础设施（基线固定 6.18.y），不随 boot 版本变；6.18.y/rkdev 一动 16 链全动（v1.9 定案）
- **patch 冲突**：上游 rebase 后该版本 workflow 红灯，冲突集中一处可见
- **版本集里缺某组件**：manifest.json 的 `missing` 数组如实记录（如 aosp-prebuilt 未上传）
- **版本台账**：`gh release download <版本tag> -p manifest.json`——每组件 repo/ref/upstream_sha/tool_sha/outputs sha256/rootfs 引用全在
