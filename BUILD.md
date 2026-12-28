# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓）

> 架构：板仓集中构建（组件仓=纯上游镜像，零 workflow）；**workflow 按内核仓细分**
> 引导链：`uboot -> (boot -> rootfs/android)`，`uboot -> rkdev rescue`（按键/命令跳入）
> 设计依据：主仓 `总体设计架构.md` v1.6 / `需求.md` v1.6

## 一、文件地图

```
.github/workflows/            22 个 = 18 组件 wrapper + 1 reusable + tool/rescue/assemble
  _component-build.yml          reusable 公共构建（detect→clone→注入 overlay→编译→发布）
  rockchip-linux-stable.yml     ┐
  ...（13 内核）                 ├ 每个=一个源码仓；板级文件在 overlay/{type}/{tag}/
  rockchip-khadas-android12.yml │（3 Android）
  rockchip-uboot*.yml           ┘（2 U-Boot）
  rkdev-tool.yml                Golang 刷机工具（品牌嵌入，tag: rkdev-tool）
  rkdev-rescue.yml              救援镜像（内核+initrd 内嵌工具，tag: rkdev-rescue）
  assemble.yml                  汇总→不可变 bundle 归档（周六 23:00 自动 / 手动随时）
scripts/                       ci/{tool,rescue,kernel,uboot,android}.sh + assemble/trim/bundle-changed
overlay/                       板级代码全集中：{kernel,android,uboot}/{tag}/ + rescue/ + brand/ + blobs/
board.env                      板级清单（唯一事实源）：组件勾选、rootfs、AOSP、归档策略
partition.yaml                 分区表（渲染 parameter.txt + flash.sh）
```

**产物两级（全部集中本仓）**：
- 组件 rolling tag（18 个，覆盖式）：`linux-stable`、`ophub-6.18`、`khadas-android12`、`uboot-vendor`、`rkdev-tool`、`rkdev-rescue`…
- 不可变 bundle 归档：`nsy-g68-bundle-v<日期>-<sha7>`（含 manifest.json 版本台账）

## 二、首次冷启动（按序执行）

```bash
git add -A && git commit -m "构建体系：workflow 按内核仓细分 v1.6" && git push
# 首次 push 自动触发全部组件 workflow（overlay/** 各自命中 paths）
# 1-2 小时后确认组件全部转绿：
gh run list --repo yifengyou/nsy-g68-plus --limit 25
# 手动归档第一份 bundle：
gh workflow run assemble --repo yifengyou/nsy-g68-plus
# 验收：
gh release list --repo yifengyou/nsy-g68-plus
```

AOSP 预置 img（启用 Android 缝合时，一次性上传）：

```bash
gh release create aosp-prebuilt --title "AOSP prebuilt" --notes "固定 img 预置" system.img vendor.img
```

## 三、日常操作

| 场景 | 操作 |
|---|---|
| 给某内核加驱动/改 dts | 改 `overlay/kernel/{tag}/patches/`（或 `dts/`）→ push，**该内核 workflow 自动重建**，产物刷新其 rolling tag |
| 单编某个内核 | `gh workflow run rockchip-kernel.yml`（或 Actions 页面 Run workflow） |
| 救援链改动 | 改 `overlay/rescue/` → push 自动触发 `rkdev-rescue` |
| 工具品牌文案 | 改 `overlay/brand/rkdev.yaml` → push 自动触发 `rkdev-tool` |
| 上游 stable 周更跟随 | **全自动**：每周六 20:00 UTC 各组件 workflow detect，上游未变即跳过；23:00 assemble 对比归档 |
| 立即跟随上游 | 各 workflow 手动 dispatch（不必等周六） |
| 归档 bundle | `gh workflow run assemble`（手动归档不参与 12 份滚动清理） |

## 四、跑通后待补齐（当前骨架的探测兜底会标注在 manifest）

1. **dts + defconfig**：各 `overlay/kernel/{tag}/dts/`、`defconfig`（无则用上游默认，manifest 标 `no-overlay-dts/default-defconfig`）
2. **partition.yaml 分区大小**：占位值，按实际 eMMC 布局校准
3. **flash.sh 刷写命令**：`rkdev` 工具功能清单定案后启用（当前为注释模板）
4. **boot.img/dtbo.img 打包格式**：mkbootimg 默认，格式定案后改 ci 脚本内打包函数

## 五、判定与排查

- **为什么这次没重建？** schedule 触发时组件 workflow 对比 `git ls-remote` 与上次 manifest 的 upstream_sha，未变即 skip（日志里 `skip=true`）——省额度不省新鲜度
- **patch 冲突**：上游 rebase 后 `git apply` 失败 → 该内核 workflow 红灯，冲突集中一处可见（集中式红利）
- **bundle 里缺某组件**：manifest.json 的 `missing` 数组如实记录（如 aosp-prebuilt 未上传）
- **版本台账**：`gh release download <bundle-tag> -p manifest.json` —— 每组件 repo/ref/upstream_sha/tool_sha/outputs sha256 全在
