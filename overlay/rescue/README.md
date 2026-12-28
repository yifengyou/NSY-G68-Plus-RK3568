# rescue 板级文件（rkdev 救援分区镜像）

对应 workflow: `.github/workflows/rockchip-ophub-linux-6.18.yml`（主链）；内核源码仓: rockchip-ophub-linux-6.18.y（纯镜像）
产物: `nsy-g68-rkdev.img`（内核 + initrd，initrd 内嵌 rkdev 工具，基底为 kdev 的 debian_trixie rootfs）

| 文件/目录 | 作用 |
|---|---|
| `dts/*.dts` | 救援定制 dts（如 rk3568-nsy-g68-plus-rkdev.dts），缺省时探测树内 rk3568*.dtb 兜底 |
| `patches/*.patch` | 救援内核增改 |
| `defconfig` | 救援内核配置；缺省用上游 defconfig |
| `init` | 可选：覆盖 initrd 的 /init（默认生成挂载+网络+shell 脚本） |
