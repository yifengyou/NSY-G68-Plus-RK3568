#!/bin/bash
# rkdev-gomod-preheat.sh —— 镜像构建时预热 rkdev 的 Go 模块缓存（失败不阻断镜像构建）
# 依据 rkdev 仓 src/go.mod 拉依赖；仓路径变化时同步改这里。
set -x
RKDEV_SRC=/rockchip/kdev/github_rockchip-rkdev.git/src
[ -d "$RKDEV_SRC" ] || { echo "rkdev src 不存在，跳过预热"; exit 0; }
command -v go >/dev/null 2>&1 || [ -x /usr/local/go/bin/go ] || { echo "无 go，跳过"; exit 0; }
command -v go >/dev/null 2>&1 || export PATH=/usr/local/go/bin:$PATH
cd "$RKDEV_SRC"
[ -f go1.25.13.linux-amd64.tar.gz ] && [ ! -x /usr/local/go/bin/go ] && tar -C /usr/local -xzf go1.25.13.linux-amd64.tar.gz
go mod download
