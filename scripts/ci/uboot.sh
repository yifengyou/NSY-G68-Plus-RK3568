#!/usr/bin/env bash
# ci/uboot.sh —— U-Boot（被各版本 workflow uboot job 内联调用；args: tag repo ref）
# tag: uboot-mainline（默认主线树；供应商树如需再启用）= overlay/uboot/{tag}/
# 产物: out/{idbloader.img, uboot.img} + out/manifest.txt（publish 步转 manifest.json）
# 策略: overlay 优先，探测兜底（RK3568 惯用 defconfig/dts）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

TAG="$1"; REPO="$2"; REF="${3:-master}"
[ -n "$REPO" ] || { echo "uboot(${TAG}): 缺 repo 参数" >&2; exit 1; }

OVL="$ROOT/overlay/uboot/${TAG}"
SRC="$(mktemp -d)/u"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache bison flex bc libssl-dev \
  python3-dev python3-pyelftools swig u-boot-tools >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH"

# ---- 注入板级 dts（U-Boot 惯例 arch/arm/dts/）----
DTB_EXPECT=""
if compgen -G "$OVL/dts/*.dts" >/dev/null; then
  cp "$OVL"/dts/*.dts "$SRC/arch/arm/dts/"
  cp "$OVL"/dts/*.dtsi "$SRC/arch/arm/dts/" 2>/dev/null || true
  DTS_BASE="$(basename "$(ls "$OVL"/dts/*.dts | head -1)")"
  DTB_EXPECT="${DTS_BASE%.dts}.dtb"
else
  # 兜底：树内 rk3568 惯用 dts（供应商树 evb；主线树 rk3568-*）
  DTB_EXPECT="$(cd "$SRC" && ls arch/arm/dts/ 2>/dev/null | grep -E '^rk3568.*\.dts$' | head -1)"
  if [ -n "$DTB_EXPECT" ]; then DTB_EXPECT="${DTB_EXPECT%.dts}.dtb"; fi
  NOTES="${NOTES}no-overlay-dts;"
fi

# ---- patches ----
if compgen -G "$OVL/patches/*.patch" >/dev/null; then
  for p in "$OVL"/patches/*.patch; do
    echo "apply $p"
    (cd "$SRC" && git apply --whitespace=nowarn "$p" || patch -p1 < "$p")
  done
fi

# ---- defconfig：overlay 优先，树内 rk3568 defconfig 探测兜底 ----
if [ -f "$OVL/defconfig" ]; then
  cp "$OVL/defconfig" "$SRC/configs/rkdev_${RKDEV_BOARD}_uboot_defconfig"
  DEF="rkdev_${RKDEV_BOARD}_uboot_defconfig"
else
  DEF="$(cd "$SRC" && ls configs/ 2>/dev/null | grep -E '^rk3568' | head -1)"
  if [ -z "$DEF" ]; then DEF="evb-rk3568_defconfig"; fi
  NOTES="${NOTES}fallback-defconfig(${DEF});"
fi

# ---- 编译 ----
make -C "$SRC" ARCH=arm CROSS_COMPILE=aarch64-linux-gnu- "$DEF" >/tmp/uboot-${TAG}-build.log 2>&1
make -C "$SRC" ARCH=arm CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" all >>/tmp/uboot-${TAG}-build.log 2>&1

# ---- 产物探测：idbloader.img / uboot.img（供应商树带打包产物；主线树拆包）----
IDB=""; UBT=""
if [ -f "$SRC/idbloader.img" ]; then IDB="idbloader.img"; fi
if [ -f "$SRC/uboot.img" ]; then UBT="uboot.img"; fi

# 供应商树：make 后常有脚本产出对（找 make 惯例脚本名，跑之）
if [ -z "$IDB" ] || [ -z "$UBT" ]; then
  for s in "$(cd "$SRC" && ls *.sh 2>/dev/null | grep -E 'mkimage|make|pack' | head -3)"; do
    [ -n "$s" ] || continue
    (cd "$SRC" && bash "./$s") >>/tmp/uboot-${TAG}-build.log 2>&1 || true
    if [ -f "$SRC/idbloader.img" ] && [ -f "$SRC/uboot.img" ]; then break; fi
  done
fi

# 主线树兜底：u-boot-dtb.bin 可经 mkimage -T rksd 拆出 idbloader
if [ -z "$IDB" ] && [ -f "$SRC/spl/u-boot-spl.bin" ]; then
  if (cd "$SRC" && mkimage -n rk3568 -T rksd -d spl/u-boot-spl.bin idbloader.img) >>/tmp/uboot-${TAG}-build.log 2>&1; then
    IDB="idbloader.img"
  fi
fi
# uboot.img 兜底：u-boot-rockchip.bin / u-boot-dtb.bin
if [ -z "$UBT" ]; then
  if [ -f "$SRC/u-boot-rockchip.bin" ]; then UBT="u-boot-rockchip.bin"; fi
fi
if [ -z "$UBT" ] && [ -f "$SRC/u-boot-dtb.bin" ]; then UBT="u-boot-dtb.bin"; fi

[ -n "$IDB" ] || NOTES="${NOTES}idbloader-missing;"
[ -n "$UBT" ] || NOTES="${NOTES}uboot-img-missing;"
{ [ -n "$IDB" ] && [ -n "$UBT" ]; } || { echo "uboot(${TAG}): 无 idbloader/uboot 产物，请补 overlay/uboot/${TAG}/（dts/defconfig）" >&2; exit 1; }

[ -n "$IDB" ] && cp "$SRC/$IDB" "$OUT/idbloader.img"
[ -n "$UBT" ] && cp "$SRC/$UBT" "$OUT/uboot.img"

cat > "$OUT/manifest.txt" <<EOF
type=uboot
tree=${TAG}
repo=${REPO}
ref=${REF}
upstream_sha=${SHA}
defconfig=${DEF}
outputs=idbloader.img,uboot.img
notes=${NOTES}
EOF
echo "uboot.sh(${TAG}) done: $(ls -l "$OUT" | head)"
