#!/usr/bin/env bash
# kdev/bin/bundle-changed.sh —— 跟随判定（repository_dispatch）：版本集 manifest vs 当前板分支 sha（任一变 → true）
# 用法: ./kdev/bin/bundle-changed.sh <版本tag>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
TAG="${1:?用法: bundle-changed.sh <版本tag>}"
TMP=$(mktemp -d)

if ! gh release view "$TAG" >/dev/null 2>&1; then echo true; exit 0; fi
gh release download "$TAG" -p set_manifest.json -O "$TMP/m.json" >/dev/null 2>&1 || { echo true; exit 0; }

cur() { git ls-remote "https://github.com/$1.git" "$2" | awk 'NR==1{print $1}'; }
check() {  # name repo ref —— manifest sha vs 板分支 sha
  OLD=$(jq -r ".components.$1.upstream_sha // empty" "$TMP/m.json")
  NEW=$(cur "$2" "$3")
  [ "$NEW" = "$OLD" ] || { CHANGED=1; echo "changed: $1 (${OLD:0:7} -> ${NEW:0:7})" >&2; }
}
CHANGED=0

BREPO=$(jq -r '.components.boot.repo // empty' "$TMP/m.json")
if [ -z "$BREPO" ]; then
  echo "changed: boot repo 未知（首建或 manifest 残缺）" >&2; echo true; exit 0
fi
check boot  "$BREPO"                    "${RKDEV_BOARD_BRANCH:?}"
check uboot "${RKDEV_UBOOT_REPO:?}"     "${RKDEV_UBOOT_REF:?}"
check tool  "${RKDEV_TOOL_REPO:?}"      "${RKDEV_TOOL_REF:?}"

# rescue 双 sha（救援内核 + 内嵌工具）
R_OLD=$(jq -r '.components.rescue.upstream_sha // empty' "$TMP/m.json")
R_NEW=$(cur "${RKDEV_RESCUE_REPO:?}" "${RKDEV_RESCUE_REF:?}")
T_OLD=$(jq -r '.components.rescue.tool_sha // empty' "$TMP/m.json")
T_NEW=$(cur "${RKDEV_TOOL_REPO:?}" "${RKDEV_TOOL_REF:?}")
if [ "$R_OLD" != "$R_NEW" ] || [ "$T_OLD" != "$T_NEW" ]; then
  CHANGED=1; echo "changed: rescue (kernel/tool)" >&2
fi

rm -rf "$TMP"
if [ "$CHANGED" -eq 1 ]; then echo true; else echo false; fi
