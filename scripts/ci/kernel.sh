#!/usr/bin/env bash
# ci/kernel.sh —— Linux 内核（被对应版本 workflow boot job 内联调用；args: tag repo ref）
# 输入: board.env + overlay/kernel/{tag}/ + overlay/blobs/
# 产物: out/{boot.img, modules.tar.xz, config} + out/manifest.txt（publish 步转 manifest.json）
# 策略: overlay 优先，探测兜底，manifest notes 标注
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

TAG="$1"; REPO="$2"; REF="${3:-master}"
OVL="$ROOT/overlay/kernel/${TAG}"
SRC="$(mktemp -d)/k"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH"

# ---- 注入板级 dts（固定路径约定）----
DTB_EXPECT="rk3568-nsy-g68-plus.dtb"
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

# ---- defconfig：overlay 优先，上游 defconfig 兜底 ----
if [ -f "$OVL/defconfig" ]; then
  cp "$OVL/defconfig" "$SRC/arch/arm64/configs/rkdev_${RKDEV_BOARD}_defconfig"
  DEF="rkdev_${RKDEV_BOARD}_defconfig"
else
  DEF="defconfig"
  NOTES="${NOTES}default-defconfig;"
fi

# ---- 编译（Image + dtbs + modules）----
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/kernel-${TAG}-build.log 2>&1
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image dtbs modules >>/tmp/kernel-${TAG}-build.log 2>&1

# ---- dtb 探测（ophub 树: product/；Rockchip SDK 树: rockchip/）----
DTB="$(cd "$SRC" && { ls "arch/arm64/boot/dts/product/$DTB_EXPECT" 2>/dev/null || \
                       ls "arch/arm64/boot/dts/rockchip/$DTB_EXPECT" 2>/dev/null || \
                       find arch/arm64/boot/dts -name "$DTB_EXPECT" -print -quit; } | head -1)"
if [ -z "$DTB" ]; then
  DTB="$(cd "$SRC" && find arch/arm64/boot/dts -name 'rk3568*.dtb' -print -quit)"
  if [ -n "$DTB" ]; then NOTES="${NOTES}fallback-dtb=$(basename "$DTB");"; fi
fi
[ -n "$DTB" ] || { echo "kernel(${TAG}): 无 dtb，请补 overlay/kernel/${TAG}/dts/" >&2; exit 1; }

# ---- modules + 板级 blobs 打包 ----
MODDIR="$(mktemp -d)"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
     INSTALL_MOD_PATH="$MODDIR" modules_install >/dev/null 2>&1
# 板级固件 blobs：GPU(libmali)、WiFi/BT firmware（v1.5：驻板仓 overlay/blobs/）
if [ -d "$ROOT/overlay/blobs" ]; then
  mkdir -p "$MODDIR/lib/firmware/rkdev-board"
  cp -a "$ROOT/overlay/blobs/." "$MODDIR/lib/firmware/rkdev-board/"
fi
(cd "$MODDIR" && tar -cJf "$OUT/modules.tar.xz" lib) || \
  (cd "$MODDIR" && tar -cJf "$OUT/modules.tar.xz" lib 2>/dev/null) || \
  { echo "kernel(${TAG}): modules 打包失败" >&2; exit 1; }
rm -rf "$MODDIR"

# ---- boot.img（⏸ 格式待定案；mkbootimg 默认）----
gzip -9 -c "$SRC/arch/arm64/boot/Image" > /tmp/Image.gz
NEED_PACK=1
if command -v mkbootimg >/dev/null 2>&1; then :;
elif sudo apt-get install -y -qq android-sdk-mkbootimg >/dev/null 2>&1 && command -v mkbootimg >/dev/null 2>&1; then :;
else NEED_PACK=0; fi

if [ "$NEED_PACK" -eq 1 ] && \
   mkbootimg --kernel /tmp/Image.gz --dtb "$SRC/$DTB" --pagesize 4096 -o "$OUT/boot.img"; then
  :
else
  NOTES="${NOTES}img-unpacked(fallback:Image.gz);"
  cp /tmp/Image.gz "$OUT/boot.img.Image.gz"
  cp "$SRC/$DTB" "$OUT/"
fi

cp "$SRC/.config" "$OUT/config"

cat > "$OUT/manifest.txt" <<EOF
type=kernel
ver=${TAG}
repo=${REPO}
ref=${REF}
upstream_sha=${SHA}
dtb=$(basename "$DTB")
outputs=boot.img,modules.tar.xz,config
notes=${NOTES}
EOF
echo "kernel.sh(${TAG}) done: $(ls -l "$OUT" | head)"
