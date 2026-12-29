#!/usr/bin/env bash
# kdev/bin/bundle-changed.sh —— set job 的 schedule 判定（v1.9 按版本）：版本集 manifest vs 当前上游 sha
# boot/uboot/tool/rescue 任一上游变化，或版本集缺失 -> true；全部一致 -> false
# 用法: ./kdev/bin/bundle-changed.sh <版本tag>   (GH_TOKEN 在环境；board.env 自读)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then . ./kdev/env/board.env; fi
TAG="${1:?用法: bundle-changed.sh <版本tag>}"
TMP=$(mktemp -d)

if ! gh release view "$TAG" >/dev/null 2>&1; then echo true; exit 0; fi
gh release download "$TAG" -p manifest.json -O "$TMP/m.json" >/dev/null 2>&1 || { echo true; exit 0; }

cur() { git ls-remote "https://github.com/$1.git" "${2:-master}" | awk 'NR==1{print $1}'; }
CHANGED=0

# boot：repo 记在版本集 manifest（自描述）
BREPO=$(jq -r '.components.boot.repo // empty' "$TMP/m.json")
if [ -z "$BREPO" ]; then
  echo "changed: boot repo 未知（首建或 manifest 残缺）" >&2; echo true; exit 0
fi
OLD=$(jq -r '.components.boot.upstream_sha // empty' "$TMP/m.json")
NEW=$(cur "$BREPO")
[ "$NEW" = "$OLD" ] || { CHANGED=1; echo "changed: boot (${OLD:0:7} -> ${NEW:0:7})" >&2; }

# uboot / tool（板级源，board.env 声明）
for c in uboot:"${RKDEV_UBOOT_REPO:?}" tool:"${RKDEV_TOOL_REPO:?}"; do
  name="${c%%:*}"; repo="${c#*:}"
  OLD=$(jq -r ".components.$name.upstream_sha // empty" "$TMP/m.json")
  NEW=$(cur "$repo")
  [ "$NEW" = "$OLD" ] || { CHANGED=1; echo "changed: $name" >&2; }
done

# rescue：救援内核 sha + 内嵌工具 sha 双查（基线固定 6.18.y）
R_OLD=$(jq -r '.components.rescue.upstream_sha // empty' "$TMP/m.json")
R_NEW=$(cur "${RKDEV_RESCUE_REPO:?}" "${RKDEV_RESCUE_REF:-master}")
T_OLD=$(jq -r '.components.rescue.tool_sha // empty' "$TMP/m.json")
T_NEW=$(cur "${RKDEV_TOOL_REPO:?}" "${RKDEV_TOOL_REF:-master}")
if [ "$R_OLD" != "$R_NEW" ] || [ "$T_OLD" != "$T_NEW" ]; then
  CHANGED=1; echo "changed: rescue (kernel ${R_OLD:0:7}->${R_NEW:0:7} tool ${T_OLD:0:7}->${T_NEW:0:7})" >&2
fi

rm -rf "$TMP"
[ "$CHANGED" -eq 1 ] && { echo true; exit 0; }
echo false
