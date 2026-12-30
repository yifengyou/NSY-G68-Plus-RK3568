#!/usr/bin/env bash
# ci/kernel.sh —— Linux 内核（args: tag repo ref=板分支）
# 板分支树内自带 dts/defconfig/rkdev-blobs，clone 即编；缺失探测兜底，记 manifest notes
# 产物: out/{boot.img, modules.tar.xz, config}
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi

TAG="$1"; REPO="$2"; REF="${3:?用法: kernel.sh <tag> <repo> <ref>}"
SRC="$(mktemp -d)/k"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH" CCACHE_DIR=/mnt/ccache    # 缓存落数据盘防根盘爆
ccache -M 2G >/dev/null 2>&1 || true                          # 限额（板仓 cache 配额 10GB 共享）

DTB_EXPECT="rk3568-nsy-g68-plus.dtb"

# defconfig: 板分支 rkdev_{board}_defconfig 优先，上游兜底
if [ -f "$SRC/arch/arm64/configs/rkdev_${RKDEV_BOARD}_defconfig" ]; then
  DEF="rkdev_${RKDEV_BOARD}_defconfig"
else
  DEF="defconfig"
  NOTES="${NOTES}default-defconfig;"
fi

make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/kernel-${TAG}-build.log 2>&1
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image dtbs modules >>/tmp/kernel-${TAG}-build.log 2>&1

# dtb 探测（ophub 树 product/，SDK 树 rockchip/）
DTB="$(cd "$SRC" && { ls "arch/arm64/boot/dts/product/$DTB_EXPECT" 2>/dev/null || \
                       ls "arch/arm64/boot/dts/rockchip/$DTB_EXPECT" 2>/dev/null || \
                       find arch/arm64/boot/dts -name "$DTB_EXPECT" -print -quit; } | head -1)"
if [ -z "$DTB" ]; then
  DTB="$(cd "$SRC" && find arch/arm64/boot/dts -name 'rk3568*.dtb' -print -quit)"
  if [ -n "$DTB" ]; then NOTES="${NOTES}fallback-dtb=$(basename "$DTB");"; fi
fi
[ -n "$DTB" ] || { echo "kernel(${TAG}): 无 dtb，请在板分支 ${REPO}@${REF} 的 arch/arm64/boot/dts/rockchip/ 补 dts" >&2; exit 1; }

# modules + 板级 blobs（板分支根 rkdev-blobs/ → lib/firmware/rkdev-board/）
MODDIR="$(mktemp -d)"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
     INSTALL_MOD_PATH="$MODDIR" modules_install >/dev/null 2>&1
if [ -d "$SRC/rkdev-blobs" ]; then
  mkdir -p "$MODDIR/lib/firmware/rkdev-board"
  cp -a "$SRC/rkdev-blobs/." "$MODDIR/lib/firmware/rkdev-board/"
else
  NOTES="${NOTES}no-board-blobs;"
fi
(cd "$MODDIR" && tar -cJf "$OUT/modules.tar.xz" lib) || \
  (cd "$MODDIR" && tar -cJf "$OUT/modules.tar.xz" lib 2>/dev/null) || \
  { echo "kernel(${TAG}): modules 打包失败" >&2; exit 1; }
rm -rf "$MODDIR"

# boot.img（mkbootimg，格式 ⏸ 待定案）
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
echo "kernel.sh(${TAG}) done"
