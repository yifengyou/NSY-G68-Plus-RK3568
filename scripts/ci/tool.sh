#!/usr/bin/env bash
# ci/tool.sh —— rkdev 刷机工具（Golang, arm64 静态, 品牌编译嵌入）
# 输入: board.env(RKDEV_TOOL_REPO/REF) + overlay/brand/rkdev.yaml
# 产物: out/rkdev + out/manifest.txt
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"

SRC="$(mktemp -d)/rkdev"
git clone --depth 1 -b "${RKDEV_TOOL_REF:-master}" "https://github.com/${RKDEV_TOOL_REPO}.git" "$SRC"
SHA="$(git -C "$SRC" rev-parse HEAD)"

# ---- 品牌配置（overlay/brand/rkdev.yaml；缺省回落 "rkdev"）----
BRAND="$ROOT/overlay/brand/rkdev.yaml"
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
repo=${RKDEV_TOOL_REPO}
ref=${RKDEV_TOOL_REF:-master}
upstream_sha=${SHA}
title=${TITLE}
outputs=rkdev
EOF
echo "tool.sh done: $(ls -l "$OUT")"
