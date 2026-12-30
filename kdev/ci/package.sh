#!/usr/bin/env bash
# ci/package.sh —— 三情况刷机包组装（args: TAG；set.sh 之后运行）
# partition=情况一: 单包 = uboot/boot/rkdev/rootfs 四镜像 + 工具
# split=情况二三: loader 包（uboot+rkdev，刷引导介质）+ 系统包（boot+rootfs+工具，刷系统存储）
# 布局: dist/{板}_{版本}_{发行版}_{日期}[_{介质}_loader].gzip；rootfs 按 manifest refs 实体化（.rar 解包）
# 包内保留 set/ 子目录布局（parameter.txt / flash.sh 路径兼容）；loader 整片合一 ⏸ 偏移表定案
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
TAG="${1:?用法: package.sh <版本tag>}"
SET="$ROOT/set"; DIST="$ROOT/dist"
MODE="${RKDEV_FLASH_MODE:-split}"
MEDIA="${RKDEV_BOOT_MEDIA:-spi}"
DATE="$(date +%Y%m%d)"
BASE="${RKDEV_BOARD}_${TAG}"
REPO="${RKDEV_REPO:-${GITHUB_REPOSITORY:?need GITHUB_REPOSITORY}}"
rm -rf "$DIST"; mkdir -p "$DIST"
TMP="$(mktemp -d)"

case "$MODE" in
  partition|split) ;;
  *) echo "WARN: 未知 RKDEV_FLASH_MODE=${MODE}——按 split 处理" >&2; MODE=split ;;
esac

command -v unrar >/dev/null 2>&1 || sudo apt-get install -y -qq unrar >/dev/null 2>&1 || true

# 刷机工具（板仓 release tag 资产；缺失降级为无工具包）
TOOLS="$TMP/tools"; mkdir -p "$TOOLS"
TOOLS_OK=1
for a in ${RKDEV_TOOLS_ASSETS:-RKDevTool_Release_v3.15.tar.gz miniloader.bin}; do
  curl -fsSL --retry 3 -o "$TOOLS/$a" \
    "https://github.com/${REPO}/releases/download/${RKDEV_TOOLS_TAG:-flash-tools}/$a" || TOOLS_OK=0
done
if [ "$TOOLS_OK" != 1 ]; then
  echo "WARN: 刷机工具资产缺失（release tag ${RKDEV_TOOLS_TAG:-flash-tools}）——包内不含工具" >&2
  rm -rf "$TOOLS"; mkdir -p "$TOOLS"
fi

# rootfs refs（manifest.json -> 逐发行版: 实体化 -> sha256 校验 -> 按模式组包）
python3 - "$SET/manifest.json" > "$TMP/distros.tsv" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1]))
for r in m.get("rootfs", []):
    print("%s\t%s\t%s" % (r.get("name", ""), r.get("url", ""), r.get("sha256", "")))
PYEOF

pack() {
  (cd "$TMP" && tar czf "$DIST/$1.gzip" "$1")
  echo "dist: $1.gzip"
}

while IFS=$'\t' read -r distro url sha; do
  [ -n "$distro" ] || continue
  rm -rf "$TMP/rarx"; mkdir -p "$TMP/rarx"
  snap="$SET/rootfs/$(basename "$url")"
  if [ -f "$snap" ]; then
    cp "$snap" "$TMP/rootfs.rar"
  elif ! curl -fsSL --retry 3 -o "$TMP/rootfs.rar" "$url"; then
    echo "WARN: rootfs 下载失败 ${distro}——跳过" >&2; continue
  fi
  if [ -n "$sha" ]; then
    if ! echo "${sha#sha256:}  $TMP/rootfs.rar" | sha256sum -c - >/dev/null 2>&1; then
      echo "WARN: rootfs sha256 不符 ${distro}——跳过" >&2; continue
    fi
  else
    echo "WARN: rootfs ref 无 sha256（${distro}）——未校验" >&2
  fi
  rootfs=""
  if unrar x -o+ -idq "$TMP/rootfs.rar" "$TMP/rarx/" >/dev/null 2>&1; then
    rootfs="$(find "$TMP/rarx" -type f -name '*.img' -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -1 | cut -f2-)"
  fi
  if [ -z "$rootfs" ]; then
    echo "WARN: rootfs 解包失败 ${distro}——.rar 原样入包" >&2
    rootfs="$TMP/rootfs.rar"
  fi

  if [ "$MODE" != partition ]; then
    n="${BASE}_${distro}_${DATE}_${MEDIA}_loader"
    rm -rf "$TMP/$n"; mkdir -p "$TMP/$n"
    cp -a "$SET/uboot" "$SET/rescue" "$SET/tool" "$TMP/$n/"
    cp "$SET/parameter.txt" "$SET/flash.sh" "$SET/manifest.json" "$TMP/$n/"
    pack "$n"
  fi

  n="${BASE}_${distro}_${DATE}"
  rm -rf "$TMP/$n"; mkdir -p "$TMP/$n"
  if [ "$MODE" = partition ]; then
    cp -a "$SET/uboot" "$SET/rescue" "$TMP/$n/"
  fi
  cp -a "$SET/boot" "$SET/tool" "$TMP/$n/"
  if [ "$rootfs" = "$TMP/rootfs.rar" ]; then
    cp "$rootfs" "$TMP/$n/$(basename "$url")"
  else
    cp "$rootfs" "$TMP/$n/rootfs.img"
  fi
  cp "$SET/parameter.txt" "$SET/flash.sh" "$SET/manifest.json" "$TMP/$n/"
  if [ "$TOOLS_OK" = 1 ]; then
    for a in "$TOOLS"/*; do
      case "$a" in
        *.tar.gz|*.tgz) tar xzf "$a" -C "$TMP/$n" ;;
        *.zip) unzip -qq "$a" -d "$TMP/$n" ;;
        *) cp "$a" "$TMP/$n/" ;;
      esac
    done
  fi
  pack "$n"

  rm -rf "$TMP/rarx" "$TMP/rootfs.rar" "$TMP/$n"
  if [ "$MODE" != partition ]; then
    rm -rf "$TMP/${BASE}_${distro}_${DATE}_${MEDIA}_loader"
  fi
done < "$TMP/distros.tsv"

n="$(ls -1 "$DIST"/*.gzip 2>/dev/null | wc -l)"
{
  echo "三情况刷机包: mode=${MODE} media=${MEDIA} 版本=${TAG} 日期=${DATE}"
  if [ "$n" -gt 0 ]; then
    (cd "$DIST" && ls -1 *.gzip) | sed 's/^/  /'
  else
    echo "  （无——本版本无 rootfs refs（android ⏸ 套法待定）或下载全失败）"
  fi
  echo "loader 整片合一 ⏸ 偏移表定案——loader 包当前为 uboot/ + rescue/ 双组件"
  echo "刷写指引: 本仓 kdev/BUILD.md；工具资产: release tag ${RKDEV_TOOLS_TAG:-flash-tools}"
} > "$DIST/README.txt"
echo "package.sh(${TAG}) done -> ${n} packages"
