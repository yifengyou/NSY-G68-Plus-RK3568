#!/usr/bin/env bash
# ci/rootfs.sh —— rootfs / AOSP 引用（引用式集成：版本集仅记 URL+sha256，rkdev 刷机时联网拉取）
# linux 版本: kdev 各发行版 rootfs refs；android 版本: 本仓 aosp-prebuilt 资产 refs
# 可选实体: RKDEV_ROOTFS_SNAPSHOT=true（linux）/ RKDEV_AOSP_STITCH=true（android）→ 下载入 out/
# 输入: args: TAG + board.env；产物: out/rootfs-refs.json（+可选快照/缝合实体）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"; mkdir -p out; OUT="$ROOT/out"
if [ -f kdev/env/board.env ]; then . ./kdev/env/board.env; fi
TAG="${1:?用法: rootfs.sh <版本tag>}"
TMP="$(mktemp -d)"

refs="$TMP/refs.json"; echo '[]' > "$refs"
miss="$TMP/miss.json"; echo '[]' > "$miss"
append_ref() {  # name url sha256
  jq --arg n "$1" --arg u "$2" --arg s "$3" '. + [{"name":$n,"url":$u,"sha256":$s}]' \
     "$refs" > "$refs.new" && mv "$refs.new" "$refs"
}
append_miss() {
  jq --arg m "$1" '. + [$m]' "$miss" > "$miss.new" && mv "$miss.new" "$miss"
}
digest_of() {  # repo tag asset —— release 资产 digest 优先，缺失则下载计算
  local d
  d="$(gh release view "$2" -R "$1" --json assets \
        -q ".assets[] | select(.name == \"$3\") | .digest // empty" 2>/dev/null | head -1 || true)"
  if [ -z "$d" ]; then
    if gh release download "$2" -R "$1" -p "$3" -O "$TMP/d.bin" >/dev/null 2>&1; then
      d="sha256:$(sha256sum "$TMP/d.bin" | cut -d' ' -f1)"; rm -f "$TMP/d.bin"
    fi
  fi
  echo "$d"
}

case "$TAG" in
  khadas-android*)
    # ---- AOSP 预置引用（固定 img 存本仓 aosp-prebuilt tag；缝合=引用可切换）----
    if ! gh release view "${RKDEV_AOSP_PREBUILT_TAG}" >/dev/null 2>&1; then
      append_miss "aosp-prebuilt(tag 不存在: ${RKDEV_AOSP_PREBUILT_TAG})"
    else
      for a in ${RKDEV_AOSP_PREBUILT_ASSETS}; do
        dg="$(digest_of "${RKDEV_REPO:-${GITHUB_REPOSITORY:?}}" "${RKDEV_AOSP_PREBUILT_TAG}" "$a")"
        if [ -n "$dg" ]; then
          append_ref "$a" \
            "https://github.com/${RKDEV_REPO:-$GITHUB_REPOSITORY}/releases/download/${RKDEV_AOSP_PREBUILT_TAG}/${a}" "$dg"
          if [ "${RKDEV_AOSP_STITCH:-false}" = "true" ]; then
            gh release download "${RKDEV_AOSP_PREBUILT_TAG}" -p "$a" -O "$OUT/$a" >/dev/null 2>&1 \
              || append_miss "aosp-stitch-download:$a"
          fi
        else
          append_miss "aosp:${a}"
        fi
      done
    fi
    ;;
  *)
    # ---- kdev rootfs 引用（URL+sha256；snapshot 可选实体入包）----
    for rf in ${RKDEV_ROOTFS_DISTROS:-}; do
      vendor="${rf%%_*}"; release="${rf#*_}"
      asset="$(gh release view "${vendor}-rootfs" -R "${RKDEV_ROOTFS_REPO:-yifengyou/kdev}" --json assets \
                -q '.assets[].name' 2>/dev/null | grep -E "^${vendor}_${release}_.+_arm64\.rar$" | head -1 || true)"
      if [ -z "$asset" ]; then append_miss "rootfs:${rf}"; continue; fi
      dg="$(digest_of "${RKDEV_ROOTFS_REPO:-yifengyou/kdev}" "${vendor}-rootfs" "$asset")"
      if [ -z "$dg" ]; then append_miss "rootfs:${rf}(digest 未知)"; continue; fi
      append_ref "$rf" \
        "https://github.com/${RKDEV_ROOTFS_REPO:-yifengyou/kdev}/releases/download/${vendor}-rootfs/${asset}" "$dg"
      if [ "${RKDEV_ROOTFS_SNAPSHOT:-false}" = "true" ]; then
        gh release download "${vendor}-rootfs" -R "${RKDEV_ROOTFS_REPO:-yifengyou/kdev}" \
          -p "$asset" -O "$OUT/$asset" >/dev/null 2>&1 || append_miss "rootfs-snapshot:$rf"
      fi
    done
    ;;
esac

jq -n --slurpfile r "$refs" --slurpfile m "$miss" '{refs: $r[0], missing: $m[0]}' > "$OUT/rootfs-refs.json"
echo "rootfs.sh(${TAG}): $(jq -r '.refs | length' "$OUT/rootfs-refs.json") refs, \
$(jq -r '.missing | length' "$OUT/rootfs-refs.json") missing"
