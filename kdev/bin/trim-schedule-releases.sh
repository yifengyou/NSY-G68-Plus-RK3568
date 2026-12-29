#!/usr/bin/env bash
# kdev/bin/trim-schedule-releases.sh —— 某版本的 schedule 快照保留最近 N 份，多余删除；手动归档不清理
# 判定依据：release notes 含 "trigger=schedule"；tag 前缀 {board}-{版本}-bundle-v
# 用法: ./kdev/bin/trim-schedule-releases.sh <版本tag> [KEEP]   (env: GITHUB_REPOSITORY, GH_TOKEN)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
TAG="${1:?用法: trim-schedule-releases.sh <版本tag> [KEEP]}"
KEEP="${2:-4}"
REPO="${GITHUB_REPOSITORY:?need GITHUB_REPOSITORY}"
if [ -f kdev/env/board.env ]; then . ./kdev/env/board.env; fi
PREFIX="${RKDEV_BUNDLE_PREFIX:-${RKDEV_BOARD:-}}-${TAG}-bundle-v"

# 候选 releases（tag 前缀匹配），按创建时间倒序；body 压平单行防 TSV 断行
gh api "repos/${REPO}/releases?per_page=100" --paginate \
  --jq ".[] | select(.tag_name | startswith(\"${PREFIX}\")) | [.created_at, .tag_name, ((.body // \"\") | gsub(\"[\\n\\r]\"; \" \"))] | @tsv" \
  | sort -r > /tmp/rels.tsv

echo "releases of ${TAG}: $(wc -l < /tmp/rels.tsv) (keep schedule-snapshots: ${KEEP})"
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
echo "trim done (${TAG} schedule snapshots kept: $((n < KEEP ? n : KEEP)))"
