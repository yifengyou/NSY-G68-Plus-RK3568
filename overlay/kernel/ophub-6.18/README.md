# ophub-6.18（kernel）板级文件

对应 workflow: `.github/workflows/rockchip-ophub-linux-6.18.yml`（主链：兼载 uboot/tool/rescue/assemble）；源码仓: https://github.com/yifengyou/rockchip-ophub-linux-6.18.y（纯镜像）
产物发布: 本仓 release 固定 tag `ophub-6.18`（覆盖式 rolling）

## 放什么（构建时自动注入源码树）

| 文件/目录 | 注入目标 | 说明 |
|---|---|---|
| `dts/*.dts` (+*.dtsi/*.dtso) | arch/arm64/boot/dts/rockchip/ | 板级设备树；**固定路径 dts → 固定路径 dtb**（铁律3） |
| `patches/*.patch` | `git apply` 按文件名序 | 板级驱动/看门狗等增改；冲突会在该 workflow 红灯暴露 |
| `defconfig` | arch/arm64/configs/ | 板级默认配置；**缺省时脚本探测上游默认并标注 fallback** |

> 目录留空也能构建（脚本走探测兜底，manifest 的 notes 会标注 no-overlay-dts / default-defconfig）；
> 出真固件前请补齐 dts 与 defconfig。
