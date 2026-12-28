#!/usr/bin/env bash
# trim-schedule-releases.sh —— schedule 快照保留最近 N 份，多余删除；手动归档不清理
# 判定依据：release notes 含 "trigger=schedule"
# 用法: ./scripts/trim-schedule-releases.sh [KEEP=12]   (env: GITHUB_REPOSITORY, GH_TOKEN)
set -euo pipefail
KEEP="${1:-12}"
REPO="${GITHUB_REPOSITORY:?need GITHUB_REPOSITORY}"
if [ -f board.env ]; then . ./board.env; fi
PREFIX="${RKDEV_BUNDLE_PREFIX:-${RKDEV_BOARD:-}}-bundle-v"

# 候选 bundle releases（tag 前缀匹配），按创建时间倒序；body 压平单行防 TSV 断行
gh api "repos/${REPO}/releases?per_page=100" --paginate \
  --jq ".[] | select(.tag_name | startswith(\"${PREFIX}\")) | [.created_at, .tag_name, ((.body // \"\") | gsub(\"[\\n\\r]\"; \" \"))] | @tsv" \
  | sort -r > /tmp/rels.tsv

echo "bundle releases: $(wc -l < /tmp/rels.tsv) (keep schedule-snapshots: ${KEEP})"
n=0
while IFS=$'\t' read -r created tag body; do
  [ -n "$tag" ] || continue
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
