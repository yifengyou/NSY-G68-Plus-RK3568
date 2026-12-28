#!/usr/bin/env bash
# assemble.sh —— 拉取本仓各组件 rolling tag 的最新资产 → 落位 bundle/ → manifest.json
#                → partition.yaml 渲染 parameter.txt/flash.sh → rootfs 引用记录 → AOSP 缝合
# 用法: ./scripts/assemble.sh bundle/
# env: GH_TOKEN, RKDEV_EVENT(push|schedule|workflow_dispatch); board.env 已 source
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ -f board.env ]; then . ./board.env; fi
BND="${1:-bundle}"
mkdir -p "$BND"
TMP="$(mktemp -d)"

# ---- tag -> bundle 子目录映射（约定优于配置）----
# rkdev-tool -> tool/  rkdev-rescue -> rescue/  uboot-mainline -> uboot/  khadas-android* -> android/{tag}/
# khadas-android* -> android/{tag}/  其余(内核) -> kernel/{tag}/
area_of() {
  case "$1" in
    rkdev-tool)      echo "tool" ;;
    rkdev-rescue)    echo "rescue" ;;
    uboot-mainline)  echo "uboot" ;;          # v1.7：uboot 默认主线树，bundle 内目录固定 uboot/
    khadas-android*) echo "android/$1" ;;
    *)               echo "kernel/$1" ;;
  esac
}

# ---- 拉取各组件 rolling tag 资产（manifest.json 保留供合并）----
MISSING=""
for tag in ${RKDEV_COMPONENTS}; do
  dst="$BND/$(area_of "$tag")"
  mkdir -p "$dst"
  if gh release view "$tag" >/dev/null 2>&1; then
    echo "fetch component: $tag -> $dst"
    gh release download "$tag" -D "$dst" >/dev/null 2>&1 || { MISSING+="component:$tag "; rm -rf "$dst"; }
  else
    echo "component tag 不存在(尚未构建): $tag"
    MISSING+="component:$tag "; rmdir "$dst" 2>/dev/null || true
  fi
done

# ---- rootfs：引用式（仅记 URL+sha256；digest 优先取 release 资产 API，缺失则下载计算）----
rootfs_json="$TMP/rootfs.json"
echo "[]" > "$rootfs_json"
miss_json="$TMP/missing.json"
# shellcheck disable=SC2086
python3 - "$miss_json" $MISSING <<'PYEOF'
import json, sys
json.dump(sys.argv[2:], open(sys.argv[1], "w"))
PYEOF
for rf in ${RKDEV_ROOTFS_DISTROS:-}; do
  vendor="${rf%%_*}"; release="${rf#*_}"
  asset="$(gh release view "${vendor}-rootfs" -R "${RKDEV_ROOTFS_REPO}" --json assets \
            -q '.assets[].name' 2>/dev/null | grep -E "^${vendor}_${release}_.+_arm64\.rar$" | head -1 || true)"
  if [ -z "$asset" ]; then
    python3 - "$miss_json" "rootfs:${rf}" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1])); m.append(sys.argv[2]); json.dump(m, open(sys.argv[1], "w"))
PYEOF
    continue
  fi
  digest="$(gh release view "${vendor}-rootfs" -R "${RKDEV_ROOTFS_REPO}" --json assets \
             -q ".assets[] | select(.name == \"${asset}\") | .digest // empty" 2>/dev/null | head -1 || true)"
  if [ -z "$digest" ]; then
    if gh release download "${vendor}-rootfs" -R "${RKDEV_ROOTFS_REPO}" -p "$asset" -O "$TMP/x.bin" >/dev/null 2>&1; then
      digest="sha256:$(sha256sum "$TMP/x.bin" | cut -d' ' -f1)"; rm -f "$TMP/x.bin"
    else
      python3 - "$miss_json" "rootfs:${rf}" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1])); m.append(sys.argv[2]); json.dump(m, open(sys.argv[1], "w"))
PYEOF
      continue
    fi
  fi
  url="https://github.com/${RKDEV_ROOTFS_REPO}/releases/download/${vendor}-rootfs/${asset}"
  jq --arg d "$rf" --arg u "$url" --arg s "$digest" '. + [{"distro":$d,"url":$u,"sha256":$s}]' \
     "$rootfs_json" > "$rootfs_json.new" && mv "$rootfs_json.new" "$rootfs_json"
done

# ---- AOSP 预置：本仓 Release（RKDEV_AOSP_PREBUILT_TAG）拉取缝合 ----
if [ -n "${RKDEV_AOSP_PREBUILT_ASSETS:-}" ]; then
  if gh release view "${RKDEV_AOSP_PREBUILT_TAG}" >/dev/null 2>&1; then
    mkdir -p "$BND/android/aosp"
    for a in ${RKDEV_AOSP_PREBUILT_ASSETS}; do
      if gh release download "${RKDEV_AOSP_PREBUILT_TAG}" -p "$a" -O "$BND/android/aosp/$a" >/dev/null 2>&1; then
        echo "aosp: $a ok"
      else
        python3 - "$miss_json" "aosp:${a}" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1])); m.append(sys.argv[2]); json.dump(m, open(sys.argv[1], "w"))
PYEOF
      fi
    done
  else
    python3 - "$miss_json" "aosp-prebuilt(release tag 不存在: ${RKDEV_AOSP_PREBUILT_TAG})" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1])); m.append(sys.argv[2]); json.dump(m, open(sys.argv[1], "w"))
PYEOF
  fi
fi

# ---- manifest.json 合并（各组件 manifest.json -> bundle 版本台账）----
python3 - "$BND" "$rootfs_json" "$miss_json" <<'PYEOF'
import json, os, sys, hashlib
bnd, rf_path, miss_path = sys.argv[1:4]
# 目录名 -> tag 逆映射（area_of 的特例）：bundle-changed.sh 按 tag 名查询 components
SPECIAL = {"tool": "rkdev-tool", "rescue": "rkdev-rescue", "uboot": "uboot-mainline"}
components, missing = {}, json.load(open(miss_path))
for dirpath, _, files in os.walk(bnd):
    if "manifest.json" not in files:
        continue
    base = os.path.basename(dirpath)
    tag = SPECIAL.get(base, base)
    m = json.load(open(os.path.join(dirpath, "manifest.json")))
    outputs = {}
    for f in files:
        p = os.path.join(dirpath, f)
        if f != "manifest.json":
            outputs[f] = "sha256:" + hashlib.sha256(open(p, "rb").read()).hexdigest()
    components[tag] = {
        "type": m.get("type", tag), "repo": m.get("repo", ""), "ref": m.get("ref", ""),
        "upstream_sha": m.get("upstream_sha", ""), "tool_sha": m.get("tool_sha", ""),
        "notes": m.get("notes", ""), "area": os.path.relpath(dirpath, bnd), "outputs": outputs,
    }
manifest = {
    "board": os.environ.get("RKDEV_BOARD", ""), "soc": os.environ.get("RKDEV_SOC", ""),
    "bundle_commit": os.environ.get("GITHUB_SHA", ""),
    "trigger": os.environ.get("RKDEV_EVENT", ""),
    "components": components,
    "rootfs": json.load(open(rf_path)),
    "missing": missing,
}
json.dump(manifest, open(os.path.join(bnd, "manifest.json"), "w"), ensure_ascii=False, indent=2)
print("manifest.json:", len(components), "components,", len(manifest["rootfs"]), "rootfs refs,", len(missing), "missing")
PYEOF

# ---- partition.yaml -> parameter.txt + flash.sh（引导链: uboot->boot->rootfs/android / ->rescue）----
python3 - "$BND" <<'PYEOF'
import yaml, sys, os
bnd = sys.argv[1]
spec = yaml.safe_load(open("partition.yaml"))
def sectors(size):
    if not size: return 0
    s = str(size).strip().upper()
    if s in ("0", "-"): return -1
    mult = {"K": 1024, "M": 1024**2, "G": 1024**3}
    for suf, m in mult.items():
        if s.endswith(suf):
            return int(round(int(s[:-1]) * m / 512))
    return int(round(int(s) / 512))
lines = [f"# generated from partition.yaml  board={spec.get('board','')}",
         "# bootflow: uboot -> (boot -> rootfs/android) / (recovery: rkdev rescue)",
         "CMDLINE: console=ttyFIQ0 earlycon root=PARTUUID=614e7807-01 rootwait"]
off = 0x8000   # 起始扇区占位（Rockchip loader 区之后，待校准）
fl = ["#!/bin/sh",
      "# flash.sh —— 由 partition.yaml 渲染；rkdev 刷写命令待工具功能清单定案（需求 ⏸）",
      "# 引导链: uboot -> boot -> rootfs/android ; uboot -> rkdev rescue",
      'RKDEV="${RKDEV:-./tool/rkdev}"', 'set -e', ""]
for p in spec.get("partitions", []):
    n, img, ref = p["name"], p.get("image") or (p.get("images") or [""])[0], p.get("rootfs_ref")
    sec = sectors(p.get("size", 0))
    if sec == -1: lines.append(f"-@0x{off:08x}({n})")
    elif sec > 0:
        lines.append(f"0x{sec:08x}@0x{off:08x}({n})"); off += sec
    if img: fl.append(f"# {n}: $RKDEV flash {n} {img}")
    if ref: fl.append(f"# {n}: $RKDEV fetch+flash {ref}   # 引用式 rootfs，见 manifest.json rootfs[].url")
open(os.path.join(bnd, "parameter.txt"), "w").write("\n".join(lines) + "\n")
open(os.path.join(bnd, "flash.sh"), "w").write("\n".join(fl) + "\n")
os.chmod(os.path.join(bnd, "flash.sh"), 0o755)
print("parameter.txt / flash.sh rendered")
PYEOF

echo "assemble.sh done -> $(find "$BND" -type f | wc -l) files"
[ -n "$MISSING" ] && echo "WARN missing components: $MISSING"
exit 0
