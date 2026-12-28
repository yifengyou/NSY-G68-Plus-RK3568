#!/usr/bin/env bash
# bundle-changed.sh —— assemble 的 schedule 判定：各组件 rolling manifest 与最新 bundle manifest 对比
# 任一组件 upstream_sha/tool_sha 变化，或板仓 commit 变化 -> true；全部一致 -> false
# 用法: ./scripts/bundle-changed.sh   (GH_TOKEN 在环境；board.env 已 source 或脚本自读)
set -euo pipefail
if [ -f board.env ]; then . ./board.env; fi

PREFIX="${RKDEV_BUNDLE_PREFIX:-nsy-g68}"
LATEST=$(gh release list --limit 50 --json tagName \
  | jq -r --arg p "${PREFIX}-bundle-v" '.[] | select(.tagName | startswith($p)) | .tagName' | head -1)

if [ -z "$LATEST" ]; then echo true; exit 0; fi
TMP=$(mktemp -d)
gh release download "$LATEST" -p manifest.json -O "$TMP/last.json" >/dev/null 2>&1 || { echo true; exit 0; }

CHANGED=0
for tag in ${RKDEV_COMPONENTS}; do
  # 组件当前 rolling manifest
  if ! gh release view "$tag" >/dev/null 2>&1; then
    CHANGED=1; echo "changed: component tag 缺失 $tag" >&2; continue
  fi
  gh release download "$tag" -p manifest.json -O "$TMP/$tag.json" >/dev/null 2>&1 || { CHANGED=1; continue; }
  NEW_UP=$(jq -r '.upstream_sha // empty' "$TMP/$tag.json")
  NEW_TL=$(jq -r '.tool_sha // empty' "$TMP/$tag.json")
  OLD_UP=$(jq -r --arg t "$tag" '.components[$t].upstream_sha // empty' "$TMP/last.json")
  OLD_TL=$(jq -r --arg t "$tag" '.components[$t].tool_sha // empty' "$TMP/last.json")
  if [ "$NEW_UP" != "$OLD_UP" ] || { [ -n "$NEW_TL" ] && [ "$NEW_TL" != "$OLD_TL" ]; }; then
    CHANGED=1; echo "changed: $tag (${OLD_UP:0:7} -> ${NEW_UP:0:7})" >&2
  fi
done
rm -rf "$TMP"
[ "$CHANGED" -eq 1 ] && { echo true; exit 0; }
echo false
