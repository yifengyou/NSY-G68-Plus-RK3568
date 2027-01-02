#!/usr/bin/env bash
# ci/tool.sh —— rkdev 刷机工具（args: tag repo ref；Golang arm64 静态，通用仓）
# rkdev 已通用化（单 master 分支、src/kdevbuild.sh、运行时设备树锚定板档案）：
#   - 品牌/更新源经 RKDEV_* 环境变量 ldflags 注入（board.env 的 RKDEV_BRAND_*）
#   - ref 固定 master；ref 若为旧板分支约定则 clone 失败回落 master
# 产物: out/rkdev（单文件；如 out/rkdev 已存在目录则先清）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi

TAG="${1:-rkdev-tool}"
REPO="${2:-${RKDEV_TOOL_REPO:?board.env 需定义 RKDEV_TOOL_REPO}}"
REF="${3:-${RKDEV_TOOL_REF:-master}}"

SRC="$(mktemp -d)/rkdev"
if ! git clone --depth 1 -b "$REF" "https://github.com/${REPO}.git" "$SRC" 2>/dev/null; then
  # 旧板分支约定已废：rkdev 通用仓单 master——clone 失败回落 master
  echo "WARN: ref ${REF} 不存在（rkdev 通用化后单 master），回落 master" >&2
  git clone --depth 1 "https://github.com/${REPO}.git" "$SRC"
  REF="master"
fi
SHA="$(git -C "$SRC" rev-parse HEAD)"
NOTES=""

# ---- 注入参数（board.env 可选；缺省走 kdevbuild.sh 内置通用默认）----
BRAND="${RKDEV_BRAND_NAME:-}"
TAGLINE="${RKDEV_BRAND_TAGLINE:-}"
REPOURL="${RKDEV_BRAND_REPOURL:-}"
API="${RKDEV_BRAND_API:-}"

ENV_ARGS=()
[ -n "$BRAND" ]   && ENV_ARGS+=( "RKDEV_BRAND=$BRAND" )
[ -n "$TAGLINE" ] && ENV_ARGS+=( "RKDEV_TAGLINE=$TAGLINE" )
[ -n "$REPOURL" ] && ENV_ARGS+=( "RKDEV_REPOURL=$REPOURL" )
[ -n "$API" ]     && ENV_ARGS+=( "RKDEV_API=$API" )

# ---- 构建：优先仓内 kdevbuild.sh（GitHub runner/容器通用）；缺则 go build 兜底 ----
if [ -x "$SRC/src/kdevbuild.sh" ]; then
  env "${ENV_ARGS[@]}" bash "$SRC/src/kdevbuild.sh" /tmp/rkdev-outy >/tmp/rkdev-build.log 2>&1 || {
    tail -20 /tmp/rkdev-build.log; exit 1; }
  [ -f /tmp/rkdev-outy/rkdev_arm64 ] || { echo "rkdev: kdevbuild.sh 产物缺失" >&2; exit 1; }
  mkdir -p "$OUT"
  rm -rf "$OUT/rkdev"
  cp /tmp/rkdev-outy/rkdev_arm64 "$OUT/rkdev"
else
  # 兜底：直接 go build（旧布局）
  LDFLAGS="-s -w -X main.boardBrand=${BRAND:-RKdev} -X main.boardRepoURL=${REPOURL:-https://github.com/yifengyou}"
  [ -n "$API" ] && LDFLAGS="$LDFLAGS -X main.boardReleaseAPI=$API"
  ( cd "$SRC" && CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/rkdev" . ) || \
    { echo "rkdev: go build 失败" >&2; exit 1; }
  NOTES="${NOTES}direct-gobuild;"
fi

chmod +x "$OUT/rkdev"
file "$OUT/rkdev"

cat > "$OUT/manifest.txt" <<EOF
type=tool
repo=${REPO}
ref=${REF}
upstream_sha=${SHA}
brand=${BRAND:-（通用默认）}
outputs=rkdev
notes=${NOTES}
EOF
echo "tool.sh done"
