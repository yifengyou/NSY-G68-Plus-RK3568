#!/usr/bin/env bash
# ci/android.sh —— Android 内核（被对应版本 workflow boot job 内联调用；args: tag repo ref）
# 范围: 仅 boot.img + dtbo.img；AOSP 其余固定 img 缝合（需求 §3.5）
# 输入: board.env + overlay/android/{tag}/
# 产物: out/{boot.img, dtbo.img} + out/manifest.txt（publish 步转 manifest.json）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

TAG="$1"; REPO="$2"; REF="${3:-master}"
OVL="$ROOT/overlay/android/${TAG}"
SRC="$(mktemp -d)/a"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH"

# ---- dts/dtbo 注入 ----
DTB_EXPECT="rk3568-nsy-g68-plus.dtb"
DTBO_EXPECT="rk3568-nsy-g68-plus.dtbo"
if compgen -G "$OVL/dts/*.dts" >/dev/null; then
  cp "$OVL"/dts/*.dts  "$SRC/arch/arm64/boot/dts/rockchip/"
  cp "$OVL"/dts/*.dtsi "$SRC/arch/arm64/boot/dts/rockchip/" 2>/dev/null || true
  cp "$OVL"/dts/*.dtso "$SRC/arch/arm64/boot/dts/rockchip/" 2>/dev/null || true
  DTS_BASE="$(basename "$(ls "$OVL"/dts/*.dts | head -1)")"
  DTB_EXPECT="${DTS_BASE%.dts}.dtb"
  DTBO_EXPECT="${DTS_BASE%.dts}.dtbo"
else
  NOTES="${NOTES}no-overlay-dts;"
fi

# ---- patches ----
if compgen -G "$OVL/patches/*.patch" >/dev/null; then
  for p in "$OVL"/patches/*.patch; do
    echo "apply $p"
    (cd "$SRC" && git apply --whitespace=nowarn "$p" || patch -p1 < "$p")
  done
fi

# ---- defconfig ----
if [ -f "$OVL/defconfig" ]; then
  cp "$OVL/defconfig" "$SRC/arch/arm64/configs/rkdev_${RKDEV_BOARD}_android_defconfig"
  DEF="rkdev_${RKDEV_BOARD}_android_defconfig"
else
  DEF="$(cd "$SRC" && ls arch/arm64/configs/ 2>/dev/null | grep -E '^(rockchip|rk3568).*defconfig$' | head -1)"
  if [ -z "$DEF" ]; then DEF="rockchip_defconfig"; fi
  NOTES="${NOTES}fallback-defconfig(${DEF});"
fi

# ---- 编译内核 ----
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/android-${TAG}-build.log 2>&1
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image dtbs >>/tmp/android-${TAG}-build.log 2>&1

# ---- dtb/dtbo 探测 ----
DTB="$(cd "$SRC" && { find arch/arm64/boot/dts -name "${DTB_EXPECT%.dtb}*.dtb" -print -quit; } )"
if [ -z "$DTB" ]; then
  DTB="$(cd "$SRC" && find arch/arm64/boot/dts -name 'rk3568*.dtb' -print -quit)"
  if [ -n "$DTB" ]; then NOTES="${NOTES}fallback-dtb=$(basename "$DTB");"; fi
fi
[ -n "$DTB" ] || { echo "android(${TAG}): 无 dtb，请补 overlay/android/${TAG}/dts/" >&2; exit 1; }
DTBO="$(cd "$SRC" && find arch/arm64/boot/dts -name '*.dtbo' -print -quit)"
if [ -z "$DTBO" ]; then NOTES="${NOTES}dtbo-missing;"; fi

# ---- 打包（mkbootimg；⏸ 格式待定案）----
gzip -9 -c "$SRC/arch/arm64/boot/Image" > /tmp/Image.gz
NEED_PACK=1
if command -v mkbootimg >/dev/null 2>&1; then :;
elif sudo apt-get install -y -qq android-sdk-mkbootimg >/dev/null 2>&1 && command -v mkbootimg >/dev/null 2>&1; then :;
else NEED_PACK=0; fi

if [ "$NEED_PACK" -eq 1 ] && \
   mkbootimg --kernel /tmp/Image.gz --dtb "$DTB" --pagesize 4096 -o "$OUT/boot.img"; then
  :
else
  NOTES="${NOTES}img-unpacked(fallback:Image.gz);"
  cp /tmp/Image.gz "$OUT/boot.img.Image.gz"
  cp "$SRC/$DTB" "$OUT/"
fi
if [ -n "$DTBO" ]; then
  if [ "$NEED_PACK" -eq 1 ]; then
    mkbootimg --kernel /tmp/Image.gz --dtb "$DTB" --second "$DTBO" --pagesize 4096 \
              -o "$OUT/dtbo.img" >>/tmp/android-${TAG}-build.log 2>&1 || cp "$SRC/$DTBO" "$OUT/dtbo.img"
  else
    cp "$SRC/$DTBO" "$OUT/dtbo.img"
  fi
fi

cat > "$OUT/manifest.txt" <<EOF
type=android
ver=${TAG}
repo=${REPO}
ref=${REF}
upstream_sha=${SHA}
dtb=$(basename "$DTB")
outputs=boot.img,dtbo.img
notes=${NOTES}
EOF
echo "android.sh(${TAG}) done: $(ls -l "$OUT" | head)"
