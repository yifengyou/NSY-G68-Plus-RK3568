#!/usr/bin/env bash
# trim-schedule-releases.sh —— schedule 快照保留最近 N 份，多余删除；手动/push 归档不清理
# 判定依据：release body 含 "trigger=schedule"
# 用法: ./scripts/trim-schedule-releases.sh [KEEP=12]   (env: GITHUB_REPOSITORY, GH_TOKEN)
set -euo pipefail
KEEP="${1:-12}"
REPO="${GITHUB_REPOSITORY:?need GITHUB_REPOSITORY}"
PREFIX="${RKDEV_BUNDLE_PREFIX:-$RKDEV_BOARD}-bundle-v"

# tag, created_at, body —— 按 created_at 倒序
gh api "repos/${REPO}/releases?per_page=100" --paginate \
  -q --arg p "${PREFIX}-bundle-v" \
  '.[] | select(.tag_name | startswith($p)) | [.tag_name, .created_at, (.body // "")] | @tsv' \
  | sort -t$'\t' -k2,2 -r > /tmp/rels.tsv

echo "bundle releases: $(wc -l < /tmp/rels.tsv) (keep schedule-snapshots: ${KEEP})"
n=0
while IFS=$'\t' read -r tag created body; do
  if echo "$body" | grep -q "trigger=schedule"; then
    n=$((n + 1))
    if [ "$n" -gt "$KEEP" ]; then
      echo "trim old schedule snapshot: $tag ($created)"
      gh release delete "$tag" --yes --cleanup-tag >/dev/null 2>&1 || true
    fi
  fi
done < /tmp/rels.tsv
rm -f /tmp/rels.tsv
echo "trim done (schedule snapshots kept: $((n < KEEP ? n : KEEP)))"
