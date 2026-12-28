# 板级固件 blobs（v1.5 定案：驻板仓，构建期打入 modules/固件包）

放置规则：本目录下的相对路径 = 目标 rootfs 的 /lib/firmware/rkdev-board/ 下路径。
例如：
- blobs/libmali.so           -> /lib/firmware/rkdev-board/libmali.so
- blobs/brcm/bcm4345c0.hcd   -> /lib/firmware/rkdev-board/brcm/bcm4345c0.hcd

> GPU(libmali)、WiFi/BT firmware 等；所有内核版本的 kernel workflow 共享本目录。
