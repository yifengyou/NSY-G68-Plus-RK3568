#!/usr/bin/env bash
# ci/spi.sh —— SPI loader 整片固件拼装（spi-full-disk job；uboot+rescue 合一整片）
# 输入: fresh-uboot/{idbloader.img,uboot.img} + fresh-rescue/${RKDEV_RESCUE_OUTPUT}
# 产物: out/spi-full.img → ${RKDEV_RELEASE_DIR:-/builder/release}/spi-full.img
# 偏移表 env 可调（⏸ 校准：需与 uboot 板分支 rescue 引导偏移一致）:
#   RKDEV_SPI_OFF_IDB（默认 0）/ RKDEV_SPI_OFF_UBOOT（默认 0x40000）/ RKDEV_SPI_OFF_RESCUE（默认 0x1000000）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
UB="$ROOT/fresh-uboot"; RS="$ROOT/fresh-rescue"
OUT="$ROOT/out"; REL="${RKDEV_RELEASE_DIR:-/builder/release}"
IDB="$UB/idbloader.img"; UBT="$UB/uboot.img"
RSC="$RS/${RKDEV_RESCUE_OUTPUT:?board.env 需定义 RKDEV_RESCUE_OUTPUT}"
for f in "$IDB" "$UBT" "$RSC"; do
  [ -f "$f" ] || { echo "ERROR: spi.sh 缺组件 $f" >&2; exit 1; }
done

OFF_IDB="${RKDEV_SPI_OFF_IDB:-0}"
OFF_UBOOT="${RKDEV_SPI_OFF_UBOOT:-0x40000}"
OFF_RESCUE="${RKDEV_SPI_OFF_RESCUE:-0x1000000}"

mkdir -p "$OUT"
img="$OUT/spi-full.img"
rm -f "$img"
python3 - "$img" "$OFF_IDB" "$IDB" "$OFF_UBOOT" "$UBT" "$OFF_RESCUE" "$RSC" <<'PYEOF'
import os, sys
img, off_idb, idb, off_ubt, ubt, off_rsc, rsc = sys.argv[1:8]
off_idb, off_ubt, off_rsc = int(off_idb, 0), int(off_ubt, 0), int(off_rsc, 0)
total = max(off_idb + os.path.getsize(idb),
            off_ubt + os.path.getsize(ubt),
            off_rsc + os.path.getsize(rsc))
with open(img, "wb") as f:
    f.truncate(total)
    for path, off in ((idb, off_idb), (ubt, off_ubt), (rsc, off_rsc)):
        f.seek(off)
        with open(path, "rb") as s:
            while chunk := s.read(1 << 20):
                f.write(chunk)
print("spi-full.img: %d bytes (idb@%#x uboot@%#x rescue@%#x)" % (total, off_idb, off_ubt, off_rsc))
PYEOF
sha256sum "$img"

sudo mkdir -p "$REL" 2>/dev/null || mkdir -p "$REL"
sudo cp -a "$img" "$REL/" 2>/dev/null || cp -a "$img" "$REL/"
echo "spi.sh done -> $REL/spi-full.img（偏移表 ⏸ 校准：RKDEV_SPI_OFF_*）"
