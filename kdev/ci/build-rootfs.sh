#!/usr/bin/env bash
# ci/build-rootfs.sh —— per-distro 系统镜像组装（build-image matrix job）
# 输入: env SET_VENDOR/SET_ROOTFS（matrix）+ output/modules.tar.xz（kernel-boot 工件，可缺）
# 产物: ${RKDEV_RELEASE_DIR:-/builder/release}/${板前缀}_<发行版>.img（rolling 覆盖）
#       + ${板前缀}_<发行版>_<时间戳>.img（快照累积）
# 步骤: kdev 资产下载（缺资产 WARN 跳过不红灯）→ unrar 实体化 → 模块注入（探测兜底）→ 落位
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
VENDOR="${SET_VENDOR:?need SET_VENDOR}"
ROOTFS="${SET_ROOTFS:?need SET_ROOTFS}"
REPO="${RKDEV_ROOTFS_REPO:-yifengyou/kdev}"
REL="${RKDEV_RELEASE_DIR:-/builder/release}"
PREFIX="${RKDEV_BUNDLE_PREFIX:-nsy-g68}"
DISTRO="${ROOTFS%.*}"
OUT="$ROOT/out"; mkdir -p "$OUT"
TMP="$(mktemp -d)"

command -v unrar >/dev/null 2>&1 || sudo apt-get install -y -qq unrar >/dev/null 2>&1 || true

url="https://github.com/${REPO}/releases/download/${VENDOR}-rootfs/${ROOTFS}"
if ! curl -fsSL --retry 3 -o "$TMP/rootfs.rar" "$url"; then
  echo "WARN: kdev 资产不存在/下载失败 ${VENDOR}-rootfs / ${ROOTFS}——跳过" >&2
  exit 0
fi

img=""
if unrar x -o+ -idq "$TMP/rootfs.rar" "$TMP/rarx/" >/dev/null 2>&1; then
  img="$(find "$TMP/rarx" -type f -name '*.img' -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -1 | cut -f2-)"
fi

if [ -z "$img" ]; then
  echo "WARN: rootfs 解包失败 ${DISTRO}——.rar 原样落位" >&2
  product="$OUT/${PREFIX}_${DISTRO}.rar"
  cp "$TMP/rootfs.rar" "$product"
else
  product="$OUT/${PREFIX}_${DISTRO}.img"
  cp "$img" "$product"

  # 模块注入（output/modules.tar.xz 内含 lib/ 前缀 → 解到挂载根；失败 WARN 不红灯）
  if [ -f output/modules.tar.xz ]; then
    loop="$(sudo losetup -Pf --show "$product" 2>/dev/null || true)"
    if [ -n "$loop" ]; then
      sudo mkdir -p /mnt/rkdev-rootfs
      if sudo mount "${loop}p1" /mnt/rkdev-rootfs 2>/dev/null || sudo mount "$loop" /mnt/rkdev-rootfs 2>/dev/null; then
        sudo tar -xJf output/modules.tar.xz -C /mnt/rkdev-rootfs/ 2>/dev/null \
          || echo "WARN: 模块解包失败 ${DISTRO}" >&2
        sync; sudo umount /mnt/rkdev-rootfs 2>/dev/null || true
      else
        echo "WARN: rootfs 挂载失败 ${DISTRO}（squashfs/异构布局）——未注入模块" >&2
      fi
      sudo losetup -d "$loop" 2>/dev/null || true
    else
      echo "WARN: losetup 失败 ${DISTRO}——未注入模块" >&2
    fi
  else
    echo "note: 无 modules.tar.xz（android 版本）——跳过模块注入"
  fi
fi

sha256sum "$product"
TS="$(date +%Y%m%d%H%M%S)"
sudo mkdir -p "$REL" 2>/dev/null || mkdir -p "$REL"
sudo cp -a "$product" "$REL/" 2>/dev/null || cp -a "$product" "$REL/"
sudo cp -a "$product" "$REL/${PREFIX}_${DISTRO}_${TS}.img" 2>/dev/null \
  || cp -a "$product" "$REL/${PREFIX}_${DISTRO}_${TS}.img"
echo "build-rootfs.sh(${DISTRO}) done -> $REL/${PREFIX}_${DISTRO}.img + _${TS}.img"
