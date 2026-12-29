#!/usr/bin/env bash
# kdev/bin/trim-schedule-releases.sh —— 某版本 schedule 快照保留最近 N 份（notes 含 trigger=schedule 才计；手动归档不清理）
# 用法: ./kdev/bin/trim-schedule-releases.sh <版本tag> [KEEP]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
TAG="${1:?用法: trim-schedule-releases.sh <版本tag> [KEEP]}"
KEEP="${2:-4}"
REPO="${GITHUB_REPOSITORY:?need GITHUB_REPOSITORY}"
PREFIX="${RKDEV_BUNDLE_PREFIX:-${RKDEV_BOARD:-}}-${TAG}-bundle-v"

# 候选（tag 前缀）按创建时间倒序；body 压平单行防 TSV 断行
gh api "repos/${REPO}/releases?per_page=100" --paginate \
  --jq ".[] | select(.tag_name | startswith(\"${PREFIX}\")) | [.created_at, .tag_name, ((.body // \"\") | gsub(\"[\\n\\r]\"; \" \"))] | @tsv" \
  | sort -r > /tmp/rels.tsv

echo "releases of ${TAG}: $(wc -l < /tmp/rels.tsv) (keep schedule snapshots: ${KEEP})"
n=0
while IFS=$'\t' read -r created tag body; do
  [ -n "$tag" ] || continue
  if echo "$body" | grep -q "trigger=schedule"; then
    n=$((n + 1))
    if [ "$n" -gt "$KEEP" ]; then
      echo "trim: $tag ($created)"
      gh release delete "$tag" --yes --cleanup-tag >/dev/null 2>&1 || true
    fi
  fi
done < /tmp/rels.tsv
rm -f /tmp/rels.tsv
echo "trim done (${TAG} kept: $((n < KEEP ? n : KEEP)))"
