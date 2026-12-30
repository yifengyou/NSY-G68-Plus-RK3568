#!/usr/bin/env bash
# ci/rescue.sh —— 救援镜像（6.18.y 板分支；定制 dts/defconfig/rkdev-init 树内）
# 输入: board.env + out-tool/rkdev（workflow 预置；跟随跳过时前次版本集兜底）
# 产物: out/${RKDEV_RESCUE_OUTPUT} + initrd.cpio.gz + Image + *.dtb
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi

SRC="$(mktemp -d)/k"
git clone --depth 1 -b "${RKDEV_RESCUE_REF:?board.env 需定义 RKDEV_RESCUE_REF}" \
  "https://github.com/${RKDEV_RESCUE_REPO:?board.env 需定义 RKDEV_RESCUE_REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache cpio p7zip-full p7zip-rar >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH" CCACHE_DIR=/mnt/ccache    # 缓存落数据盘防根盘爆
ccache -M 2G >/dev/null 2>&1 || true                          # 限额（板仓 cache 配额 10GB 共享）

DTB_EXPECT="rk3568-nsy-g68-plus-rkdev.dtb"

# defconfig: 板分支 rkdev_rescue_defconfig 优先，上游兜底
if [ -f "$SRC/arch/arm64/configs/rkdev_rescue_defconfig" ]; then
  DEF="rkdev_rescue_defconfig"
else
  DEF="defconfig"
  NOTES="${NOTES}default-defconfig;"
fi

make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/rescue-build.log 2>&1
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image dtbs >>/tmp/rescue-build.log 2>&1

# dtb: 期望名 -> 树内 rk3568*.dtb 兜底
DTB="$(cd "$SRC" && { ls "arch/arm64/boot/dts/rockchip/$DTB_EXPECT" 2>/dev/null || \
                       find arch/arm64/boot/dts -name "$DTB_EXPECT" -print -quit; } )"
if [ -z "$DTB" ]; then
  DTB="$(cd "$SRC" && find arch/arm64/boot/dts -name 'rk3568*.dtb' -print -quit)"
  if [ -n "$DTB" ]; then NOTES="${NOTES}fallback-dtb=$(basename "$DTB");"; fi
fi
[ -n "$DTB" ] || { echo "rescue: 无 rk3568 dtb，请在 6.18.y 板分支 ${RKDEV_RESCUE_REPO}@${RKDEV_RESCUE_REF} 补 dts" >&2; exit 1; }

# initrd: kdev rootfs 解包为基底 + 注入 rkdev + /init
RF="${RKDEV_RESCUE_ROOTFS:-debian_trixie}"
VENDOR="${RF%%_*}"; RELEASE="${RF#*_}"
WORK="$(mktemp -d)"; RFS="$WORK/rootfs"; mkdir -p "$RFS"
ASSET="$(gh release view "${VENDOR}-rootfs" -R "${RKDEV_ROOTFS_REPO:-yifengyou/kdev}" \
          --json assets -q '.assets[].name' 2>/dev/null | grep -E "^${VENDOR}_${RELEASE}_.*arm64\.rar$" | head -1 || true)"
if [ -n "$ASSET" ]; then
  gh release download "${VENDOR}-rootfs" -R "${RKDEV_ROOTFS_REPO:-yifengyou/kdev}" -p "$ASSET" -O "$WORK/r.rar" >/dev/null
  (cd "$WORK" && { unrar x -o+ r.rar >/dev/null 2>&1 || 7z x -y r.rar >/dev/null 2>&1 || true; })
  IMG="$(find "$WORK" -maxdepth 2 -name '*.img' -not -name '.*' | head -1)"
  if [ -n "$IMG" ]; then
    sudo mkdir -p "$WORK/mnt"
    sudo mount -o loop,ro "$IMG" "$WORK/mnt"
    sudo cp -a "$WORK/mnt/." "$RFS/"
    sudo umount "$WORK/mnt"
  else
    SRCDIR="$(find "$WORK" -maxdepth 2 -type d -name 'rootfs*' | head -1)"
    if [ -n "$SRCDIR" ]; then cp -a "$SRCDIR/." "$RFS/"; fi
  fi
else
  NOTES="${NOTES}kdev-rootfs-missing(${RF});"
fi
[ -x "$RFS/bin/sh" ] || { echo "rescue: initrd 基底无 /bin/sh（kdev rootfs 拉取/解包失败）" >&2; exit 1; }

sudo install -m 0755 "$ROOT/out-tool/rkdev" "$RFS/usr/bin/rkdev"
# /init: 板分支根 rkdev-init 优先，否则生成默认入口
if [ -f "$SRC/rkdev-init" ]; then
  sudo install -m 0755 "$SRC/rkdev-init" "$RFS/init"
else
  sudo tee "$RFS/init" >/dev/null <<'EOF'
#!/bin/sh
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev 2>/dev/null
echo "rkdev rescue: starting..."
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
(ip link set lo up; udhcpc -i eth0 2>/dev/null || dhclient eth0 2>/dev/null) &
exec setsid /bin/sh -l
EOF
  sudo chmod 0755 "$RFS/init"
fi
(cd "$RFS" && sudo find . | sudo cpio -H newc -o 2>/dev/null | gzip -1) > "$OUT/initrd.cpio.gz"

# rkdev.img（boot.img 格式，⏸ 格式可替换）
gzip -9 -c "$SRC/arch/arm64/boot/Image" > /tmp/Image.gz
NEED_PACK=1
if command -v mkbootimg >/dev/null 2>&1; then :;
elif sudo apt-get install -y -qq android-sdk-mkbootimg >/dev/null 2>&1 && command -v mkbootimg >/dev/null 2>&1; then :;
else NEED_PACK=0; fi

if [ "$NEED_PACK" -eq 1 ] && \
   mkbootimg --kernel /tmp/Image.gz --dtb "$SRC/$DTB" --ramdisk "$OUT/initrd.cpio.gz" \
             --pagesize 4096 -o "$OUT/${RKDEV_RESCUE_OUTPUT}"; then
  :
else
  NOTES="${NOTES}img-unpacked(fallback:Image.gz+dtb);"
  cp /tmp/Image.gz "$OUT/${RKDEV_RESCUE_OUTPUT}.Image.gz"
fi

cp "$SRC/arch/arm64/boot/Image" "$OUT/Image"
cp "$SRC/$DTB" "$OUT/"
cp "$SRC/.config" "$OUT/rescue.config"

cat > "$OUT/manifest.txt" <<EOF
type=rescue
repo=${RKDEV_RESCUE_REPO}
ref=${RKDEV_RESCUE_REF}
upstream_sha=${SHA}
initrd_base=${RF}
dtb=$(basename "$DTB")
outputs=${RKDEV_RESCUE_OUTPUT},initrd.cpio.gz,Image
notes=${NOTES}
EOF
echo "rescue.sh done"
