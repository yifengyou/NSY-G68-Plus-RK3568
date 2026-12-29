#!/usr/bin/env bash
# ci/rescue.sh —— 救援分区镜像（recovery = 内核 6.18.y + initrd，initrd 内嵌 rkdev 工具）
# 输入: board.env(RKDEV_RESCUE_*) + overlay/rescue/{dts,patches,defconfig,init?}
#       + out-tool/rkdev（workflow 步预置：同 run rkdev job 产物，schedule 跳过时从前次版本集兜底）
# 产物: out/${RKDEV_RESCUE_OUTPUT} + out/initrd.cpio.gz + out/Image + out/*.dtb + out/manifest.txt
# 策略: overlay 优先；缺失项探测兜底并记入 manifest notes（不阻塞全链）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"
OVL="$ROOT/overlay/rescue"

SRC="$(mktemp -d)/k"
git clone --depth 1 -b "${RKDEV_RESCUE_REF:-master}" "https://github.com/${RKDEV_RESCUE_REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache cpio p7zip-full p7zip-rar >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH"

# ---- 注入板级 dts（固定路径约定）----
DTB_EXPECT="rk3568-nsy-g68-plus-rkdev.dtb"
if compgen -G "$OVL/dts/*.dts" >/dev/null; then
  cp "$OVL"/dts/*.dts "$SRC/arch/arm64/boot/dts/rockchip/"
  DTS_BASE="$(basename "$(ls "$OVL"/dts/*.dts | head -1)")"
  DTB_EXPECT="${DTS_BASE%.dts}.dtb"
else
  NOTES="${NOTES}no-overlay-dts;"
fi

# ---- patches 按文件名序 apply（绝对路径，冲突即红灯集中暴露）----
if compgen -G "$OVL/patches/*.patch" >/dev/null; then
  for p in "$OVL"/patches/*.patch; do
    echo "apply $p"
    (cd "$SRC" && git apply --whitespace=nowarn "$p" || patch -p1 < "$p")
  done
fi

# ---- defconfig ----
if [ -f "$OVL/defconfig" ]; then
  cp "$OVL/defconfig" "$SRC/arch/arm64/configs/rkdev_rescue_defconfig"
  DEF="rkdev_rescue_defconfig"
else
  DEF="defconfig"
  NOTES="${NOTES}default-defconfig;"
fi

# ---- 编内核 ----
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/rescue-build.log 2>&1
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image dtbs >>/tmp/rescue-build.log 2>&1

# dtb：期望名 -> 树内 rk3568*.dtb 兜底
DTB="$(cd "$SRC" && { ls "arch/arm64/boot/dts/rockchip/$DTB_EXPECT" 2>/dev/null || \
                       find arch/arm64/boot/dts -name "$DTB_EXPECT" -print -quit; } )"
if [ -z "$DTB" ]; then
  DTB="$(cd "$SRC" && find arch/arm64/boot/dts -name 'rk3568*.dtb' -print -quit)"
  if [ -n "$DTB" ]; then NOTES="${NOTES}fallback-dtb=$(basename "$DTB");"; fi
fi
[ -n "$DTB" ] || { echo "rescue: 无 rk3568 dtb，请补 overlay/rescue/dts/" >&2; exit 1; }

# ---- initrd：kdev rootfs（arm64 完整用户态）解包为基底 + 注入 rkdev + /init ----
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
# /init：overlay 覆盖优先，否则生成默认救援入口
if [ -f "$OVL/init" ]; then
  sudo install -m 0755 "$OVL/init" "$RFS/init"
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

# ---- 打包 rkdev.img（boot.img 格式；⏸ 格式点可替换）----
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
ref=${RKDEV_RESCUE_REF:-master}
upstream_sha=${SHA}
initrd_base=${RF}
dtb=$(basename "$DTB")
outputs=${RKDEV_RESCUE_OUTPUT},initrd.cpio.gz,Image
notes=${NOTES}
EOF
echo "rescue.sh done: $(ls -l "$OUT" | head)"
