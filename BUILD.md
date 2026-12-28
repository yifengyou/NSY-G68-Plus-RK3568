# BUILD —— 构建体系操作手册（NSY-G68-Plus 板仓）

> 架构：板仓集中构建（组件仓=纯上游镜像，零 workflow）；**workflows 目录只保留内核 workflow**
> 主链：`rockchip-ophub-linux-6.18.yml` ＝ 6.18 内核 + U-Boot（默认 `rockchip-uboot-mainline`）+ rkdev 工具 + rkdev 救援（基线仅 6.18.y）+ assemble 归档
> 引导链：`uboot -> (boot -> rootfs/android)`，`uboot -> rkdev rescue`（按键/命令跳入）
> 设计依据：主仓 `总体设计架构.md` v1.7 / `需求.md` v1.7

## 一、文件地图

```
.github/workflows/            17 个文件 = 16 内核 wrapper + 1 reusable 引擎（无其他 workflow）
  _component-build.yml          reusable 公共构建：detect→clone→注入 overlay→编译→发布 rolling tag
  rockchip-ophub-linux-6.18.yml ★主链：kernel+uboot+tool+rescue 四组件 + assemble 归档 job
  rockchip-linux-stable.yml     ┐
  ...（其余 12 内核）             ├ 每个=一个源码仓（纯镜像）；板级文件在 overlay/{type}/{tag}/
  rockchip-khadas-android14.yml ┘（3 Android）
  ※ rockchip-uboot*.yml / rkdev-tool.yml / rkdev-rescue.yml / assemble.yml 已并入主链（v1.7）
scripts/                       ci/{tool,rescue,kernel,uboot,android}.sh + assemble/bundle-changed/trim
overlay/                       板级代码全集中：{kernel,android,uboot}/{tag}/ + rescue/ + brand/ + blobs/
board.env                      板级清单（唯一事实源）：组件勾选、rootfs、AOSP、归档策略
partition.yaml                 分区表（assemble 渲染 parameter.txt + flash.sh）
```

**产物两级（全部集中本仓 Release）**：
- 组件 rolling tag（19 个，覆盖式，先传新再清旧）：`ophub-6.18`、`uboot-mainline`、`rkdev-tool`、`rkdev-rescue`、`linux-stable`…`khadas-android14`
- 不可变 bundle 归档：`nsy-g68-bundle-v<日期>-<sha7>`（manifest.json 版本台账；资产名=路径下划线化）

## 二、主链 job 拓扑（rockchip-ophub-linux-6.18.yml）

```
kernel(6.18.y) ─┐
uboot(主线树)   ─┤
tool(rkdev)    ─┼─> rescue（needs: tool；initrd 内嵌工具，取自 rkdev-tool tag）─┐
                └──────────────────────────────────────────────────> assemble（needs 全部）
```

| 触发 | 行为 |
|---|---|
| push（board.env / overlay 主链路径） | 全链重建 + 立即归档新 bundle |
| 周六 20:00 schedule | 各组件 detect：上游未变即 skip；**本 run 不归档** |
| 周六 23:00 schedule（第二 cron） | 组件全部就绪后 assemble 汇总；bundle-changed 全未变则跳过 |
| workflow_dispatch | 全链重建 + 立即归档 |

> 23:00 才归档的原因：等 16 个内核 workflow 的 20:00 上游跟随全部完成，bundle 不出现半新半旧。

## 三、首次冷启动（按序执行）

```bash
git add -A && git commit -m "构建体系 v1.7：只留内核 workflow，uboot/rkdev/assemble 并入主链" && git push
# push 自动触发：主链（kernel/uboot/tool/rescue/assemble）+ 15 个内核 wrapper（overlay 路径命中）
gh run list --repo yifengyou/nsy-g68-plus --limit 25     # 1-2 小时后确认全绿
gh release list --repo yifengyou/nsy-g68-plus            # 19 个组件 tag + 首个 bundle
```

AOSP 预置 img（启用 Android 缝合时一次性上传）：

```bash
gh release create aosp-prebuilt --title "AOSP prebuilt" --notes "固定 img 预置" system.img vendor.img
```

## 四、日常操作

| 场景 | 操作 |
|---|---|
| 给某内核加驱动/改 dts | 改 `overlay/kernel/{tag}/patches/`（或 `dts/`）→ push，该内核 workflow 自动重建并刷新 rolling tag；要新 bundle 再 dispatch 主链 |
| 改救援链 / U-Boot / 品牌文案 | 改 `overlay/rescue/`、`overlay/uboot/uboot-mainline/`、`overlay/brand/` → push 主链自动全链重建+归档 |
| 单编某内核 | `gh workflow run rockchip-kernel.yml`（或 Actions 页 Run workflow） |
| 上游跟随 | **全自动**：周六 20:00 各 workflow detect 未变即跳过；23:00 主链 assemble 对比归档 |
| 立即跟随上游 | 对应 workflow 手动 dispatch；急出 bundle → dispatch 主链 |
| 改板级固件 blobs | 改 `overlay/blobs/` → push 触发全部 13 个内核 workflow |

## 五、跑通后待补齐（骨架探测兜底会标注在 manifest notes）

1. 各 `overlay/kernel/{tag}/dts/`、`defconfig`（无则上游默认 + notes 标注 no-overlay-dts / default-defconfig）
2. `partition.yaml` 分区大小占位值校准
3. `flash.sh` 刷写命令（rkdev 功能清单定案后启用，当前为注释模板）
4. boot.img/dtbo.img 打包格式（mkbootimg 默认，⏸ 定案后改 ci 脚本）

## 六、判定与排查

- **为何周六 20:00 的主链 run 没有归档？** 设计如此——20:00 只跟随，23:00（第二 schedule）才 assemble
- **为何这次没重建？** schedule 且上游 sha 未变 → detect `skip=true`（日志可见）——省额度不省新鲜度
- **patch 冲突**：上游 rebase 后该内核 workflow 红灯，冲突集中一处可见
- **bundle 里缺某组件**：manifest.json 的 `missing` 数组如实记录（如 aosp-prebuilt 未上传）
- **版本台账**：`gh release download <bundle-tag> -p manifest.json`——每组件 repo/ref/upstream_sha/tool_sha/outputs sha256 全在
