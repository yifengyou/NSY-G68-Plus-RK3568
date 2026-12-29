#!/usr/bin/env bash
# ci/uboot.sh —— U-Boot（被各版本 workflow uboot job 内联调用；args: tag repo ref）
# v1.10: ref=板分支——dts/patches/defconfig 直接 commit 在组件仓板分支树内，无注入步骤
#        板分支约定: dts→arch/arm/dts/；defconfig→configs/rkdev_${RKDEV_BOARD}_uboot_defconfig
# 产物: out/{idbloader.img, uboot.img} + out/manifest.txt（publish 步转 manifest.json）
# 策略: 板分支树内自带优先，探测兜底（RK3568 惯用 defconfig/dts）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

TAG="$1"; REPO="$2"; REF="${3:?用法: uboot.sh <tag> <repo> <ref=板分支>}"
[ -n "$REPO" ] || { echo "uboot(${TAG}): 缺 repo 参数" >&2; exit 1; }

SRC="$(mktemp -d)/u"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

sudo apt-get update -qq >/dev/null
sudo apt-get install -y -qq gcc-aarch64-linux-gnu ccache bison flex bc libssl-dev \
  python3-dev python3-pyelftools swig u-boot-tools >/dev/null 2>&1 || true
export PATH="/usr/lib/ccache:$PATH"

# ---- dts：板分支树内自带（U-Boot 惯例 arch/arm/dts/；主线树 rk3568-* / 供应商树 evb 由分支决定）----

# ---- defconfig：板分支 rkdev_{board}_uboot_defconfig 优先，树内 rk3568 探测兜底 ----
if [ -f "$SRC/configs/rkdev_${RKDEV_BOARD}_uboot_defconfig" ]; then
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
{ [ -n "$IDB" ] && [ -n "$UBT" ]; } || { echo "uboot(${TAG}): 无 idbloader/uboot 产物，请在板分支 ${REPO}@${REF} 补 dts/defconfig" >&2; exit 1; }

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
