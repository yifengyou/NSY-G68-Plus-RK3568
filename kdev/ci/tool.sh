#!/usr/bin/env bash
# ci/tool.sh —— rkdev 刷机工具（Golang, arm64 静态, 品牌编译嵌入）
# v1.10: ref=板分支——品牌配置 rkdev-brand.yaml 直接 commit 在 rkdev 仓板分支根
# 输入: args: tag repo ref（各版本 workflow rkdev job 内联调用；缺省回落 board.env）
# 产物: out/rkdev + out/manifest.txt（publish 步转 manifest.json）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

TAG="${1:-rkdev-tool}"
REPO="${2:-${RKDEV_TOOL_REPO:-}}"
REF="${3:-${RKDEV_TOOL_REF:-master}}"
[ -n "$REPO" ] || { echo "tool: 缺 repo（参数或 board.env RKDEV_TOOL_REPO）" >&2; exit 1; }

SRC="$(mktemp -d)/rkdev"
git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"

# ---- 品牌配置（板分支根 rkdev-brand.yaml；缺省回落 "rkdev"）----
BRAND="$SRC/rkdev-brand.yaml"
TITLE="rkdev"
TITLE_VAR="main.RKDEV_TITLE"
if [ -f "$BRAND" ]; then
  T="$(sed -n 's/^[[:space:]]*RKDEV_TITLE:[[:space:]]*"\{0,1\}\(.*\)"\{0,1\}[[:space:]]*$/\1/p' "$BRAND" | head -1)"
  if [ -n "$T" ]; then TITLE="$T"; fi
  V="$(sed -n 's/^[[:space:]]*RKDEV_TITLE_VAR:[[:space:]]*\(.*\)[[:space:]]*$/\1/p' "$BRAND" | head -1)"
  if [ -n "$V" ]; then TITLE_VAR="$V"; fi
fi

# ---- 构建（顶层 main 包优先，cmd/rkdev 兜底；-X 指向不存在 symbol 仅告警不致败）----
LDFLAGS="-s -w -X ${TITLE_VAR}=${TITLE}"
cd "$SRC"
if ! CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/rkdev" . ; then
  CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/rkdev" ./cmd/rkdev
fi
cd "$ROOT"

chmod +x "$OUT/rkdev"
file "$OUT/rkdev"

cat > "$OUT/manifest.txt" <<EOF
type=tool
repo=${REPO}
ref=${REF}
upstream_sha=${SHA}
title=${TITLE}
outputs=rkdev
EOF
echo "tool.sh done: $(ls -l "$OUT")"
