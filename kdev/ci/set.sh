#!/usr/bin/env bash
# ci/set.sh —— 版本完整集组装（args: TAG）
# fresh 优先；schedule 跳过组件从前次版本集兜底；缺失记 manifest missing
# 布局: set/{uboot,tool,rescue,boot}/(+rootfs|aosp 可选) + parameter.txt + flash.sh + manifest.json
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
if [ -f kdev/env/board.env ]; then set -a; . ./kdev/env/board.env; set +a; fi
TAG="${1:?用法: set.sh <版本tag>}"
FRESH="$ROOT/fresh"; SET="$ROOT/set"
rm -rf "$SET"; mkdir -p "$SET"
TMP="$(mktemp -d)"; : > "$TMP/missing.parts"

# PyYAML 兜底（partition 渲染用）
python3 -c 'import yaml' 2>/dev/null \
  || sudo apt-get install -y -qq python3-yaml >/dev/null 2>&1 \
  || python3 -m pip install --quiet pyyaml

# job -> set 子目录（rkdev 产物落 tool/）
dir_of() { case "$1" in uboot) echo uboot ;; rkdev) echo tool ;; rescue) echo rescue ;; boot) echo boot ;; *) echo "$1" ;; esac; }

# 前次版本集（carry-forward 源）
PREV="$TMP/prev.json"
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release download "$TAG" -p set_manifest.json -O "$PREV" >/dev/null 2>&1 || rm -f "$PREV"
fi

# 四组件: fresh 优先，前次兜底
for p in uboot rkdev boot rescue; do
  d="$(dir_of "$p")"
  src="$FRESH/out-$p"
  if [ -f "$src/manifest.txt" ]; then
    mkdir -p "$SET/$d"
    cp -a "$src"/. "$SET/$d/"
    rm -f "$SET/$d/manifest.txt" "$SET/$d/build.log" "$SET/$d/skip"
    cp "$src/manifest.txt" "$TMP/$p.kv"
    echo "set/$d: fresh"
  elif [ -f "$PREV" ]; then
    mkdir -p "$SET/$d" "$TMP/carry"
    gh release download "$TAG" -p "set_${d}_*" -D "$TMP/carry" >/dev/null 2>&1 || true
    for a in "$TMP/carry/set_${d}"_*; do
      [ -f "$a" ] || continue
      mv "$a" "$SET/$d/${a##*set_${d}_}"
    done
    if [ -n "$(ls -A "$SET/$d" 2>/dev/null)" ]; then
      echo "set/$d: carry-forward"
    else
      echo "WARN set/$d: 前次版本集无该组件资产" >&2
      echo "MISSING:$p" >> "$TMP/missing.parts"
    fi
  else
    echo "WARN set/$d: 无 fresh 产物且无前次版本集" >&2
    echo "MISSING:$p" >> "$TMP/missing.parts"
  fi
done

# rootfs/AOSP 引用（+可选快照/缝合实体）
if [ -f "$FRESH/out-rootfs/rootfs-refs.json" ]; then
  cp "$FRESH/out-rootfs/rootfs-refs.json" "$TMP/rootfs-refs.json"
  find "$FRESH/out-rootfs" -maxdepth 1 -type f ! -name rootfs-refs.json -print | while IFS= read -r f; do
    case "$TAG" in
      khadas-android*) mkdir -p "$SET/aosp";  cp -a "$f" "$SET/aosp/"  ;;
      *)               mkdir -p "$SET/rootfs"; cp -a "$f" "$SET/rootfs/" ;;
    esac
  done
else
  echo '{"refs": [], "missing": []}' > "$TMP/rootfs-refs.json"
  echo "MISSING:rootfs-refs" >> "$TMP/missing.parts"
fi

# manifest.json 合并（fresh 元数据 + 前次兜底 + 引用 refs + 实体 sha256）
python3 - "$SET" "$TMP" "$TAG" <<'PYEOF'
import json, os, sys, hashlib
set_dir, tmp, tag = sys.argv[1:4]
NAME = {"uboot": "uboot", "rkdev": "tool", "boot": "boot", "rescue": "rescue"}
def kv(path):
    d = {}
    for line in open(path):
        line = line.strip()
        if "=" in line:
            k, v = line.split("=", 1); d[k] = v
    return d
prev = {}
if os.path.exists(os.path.join(tmp, "prev.json")):
    try:
        prev = json.load(open(os.path.join(tmp, "prev.json"))).get("components", {})
    except Exception:
        prev = {}
missing = []
for l in open(os.path.join(tmp, "missing.parts")):
    l = l.strip()
    if l:
        missing.append(l.replace("MISSING:", "component:", 1))
components = {}
for p in ["uboot", "rkdev", "boot", "rescue"]:
    name = NAME[p]; d = os.path.join(set_dir, name)
    outputs = {}
    if os.path.isdir(d):
        for f in sorted(os.listdir(d)):
            fp = os.path.join(d, f)
            if os.path.isfile(fp):
                outputs[f] = "sha256:" + hashlib.sha256(open(fp, "rb").read()).hexdigest()
    comp = {"outputs": outputs, "fresh": False}
    fkv = os.path.join(tmp, p + ".kv")
    if os.path.exists(fkv):
        m = kv(fkv)
        comp.update({"type": m.get("type", name), "repo": m.get("repo", ""), "ref": m.get("ref", ""),
                     "upstream_sha": m.get("upstream_sha", ""), "notes": m.get("notes", ""), "fresh": True})
        if m.get("tool_sha"):
            comp["tool_sha"] = m["tool_sha"]
    elif name in prev:
        for k, v in prev[name].items():
            if k != "outputs":
                comp[k] = v
    components[name] = comp
refs = {"refs": [], "missing": []}
rp = os.path.join(tmp, "rootfs-refs.json")
if os.path.exists(rp):
    refs = json.load(open(rp))
missing += refs.get("missing", [])
manifest = {
    "board": os.environ.get("RKDEV_BOARD", ""), "soc": os.environ.get("RKDEV_SOC", ""),
    "boot_media": os.environ.get("RKDEV_BOOT_MEDIA", ""),
    "version": tag, "default_version": os.environ.get("RKDEV_DEFAULT_VERSION", ""),
    "set_commit": os.environ.get("GITHUB_SHA", ""), "trigger": os.environ.get("RKDEV_EVENT", ""),
    "components": components,
    "rootfs": [], "aosp": [],
    "missing": missing,
}
if tag.startswith("khadas-android"):
    manifest["aosp"] = refs.get("refs", [])
else:
    manifest["rootfs"] = refs.get("refs", [])
json.dump(manifest, open(os.path.join(set_dir, "manifest.json"), "w"), ensure_ascii=False, indent=2)
print("manifest.json: components=%d rootfs=%d aosp=%d missing=%d" % (
    len(components), len(manifest["rootfs"]), len(manifest["aosp"]), len(missing)))
PYEOF

# partition.yaml -> parameter.txt + flash.sh（loader 写入目标 = RKDEV_BOOT_MEDIA）
python3 - "$SET" <<'PYEOF'
import yaml, sys, os
bnd, media = sys.argv[1], os.environ.get("RKDEV_BOOT_MEDIA", "emmc")
spec = yaml.safe_load(open("kdev/conf/partition.yaml"))
def sectors(size):
    if not size:
        return 0
    s = str(size).strip().upper()
    if s in ("0", "-"):
        return -1
    mult = {"K": 1024, "M": 1024**2, "G": 1024**3}
    for suf, m in mult.items():
        if s.endswith(suf):
            return int(round(int(s[:-1]) * m / 512))
    return int(round(int(s) / 512))
lines = ["# generated from partition.yaml  board=%s" % spec.get("board", ""),
         "# bootflow(%s): loader -> (boot -> rootfs/android) / (recovery: rkdev rescue)" % media,
         "CMDLINE: console=ttyFIQ0 earlycon root=PARTUUID=614e7807-01 rootwait"]
off = 0x8000   # 起始扇区占位，待校准
fl = ["#!/bin/sh",
      "# flash.sh —— partition.yaml 渲染；rkdev 命令⏸待工具功能清单定案",
      "# 引导链(%s): loader -> boot -> rootfs/android ; loader -> rescue" % media,
      'RKDEV="${RKDEV:-./tool/rkdev}"', 'set -e', "",
      "# loader(%s): $RKDEV write-loader %s uboot/idbloader.img uboot/uboot.img" % (media, media)]
for p in spec.get("partitions", []):
    n, img, ref = p["name"], p.get("image") or (p.get("images") or [""])[0], p.get("rootfs_ref")
    sec = sectors(p.get("size", 0))
    if sec == -1:
        lines.append("-@0x%08x(%s)" % (off, n))
    elif sec > 0:
        lines.append("0x%08x@0x%08x(%s)" % (sec, off, n)); off += sec
    if img:
        fl.append("# %s: $RKDEV flash %s %s" % (n, n, img))
    if ref:
        fl.append("# %s: $RKDEV fetch+flash %s   # 引用式，见 manifest.json rootfs[].url" % (n, ref))
open(os.path.join(bnd, "parameter.txt"), "w").write("\n".join(lines) + "\n")
open(os.path.join(bnd, "flash.sh"), "w").write("\n".join(fl) + "\n")
os.chmod(os.path.join(bnd, "flash.sh"), 0o755)
print("parameter.txt / flash.sh rendered (boot_media=%s)" % media)
PYEOF

echo "set.sh(${TAG}) done -> $(find "$SET" -type f | wc -l) files"
exit 0
