# Armbian 编译环境 Dockerfile (Ubuntu 22.04 LTS)
FROM ubuntu:22.04

# 设置环境变量 (避免交互式提示)
ENV DEBIAN_FRONTEND=noninteractive \
    TZ=UTC

# 安装基础依赖和构建工具
RUN sed -i 's/archive.ubuntu.com/mirrors.ustc.edu.cn/g' /etc/apt/sources.list \
    && sed -i 's/security.ubuntu.com/mirrors.ustc.edu.cn/g' /etc/apt/sources.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
    acl \
    aptly \
    arch-test \
    aria2 \
    autoconf \
    automake \
    axel \
    bash \
    bc \
    binfmt-support \
    bison \
    binutils \
    binutils-aarch64-linux-gnu \
    bsdextrautils \
    build-essential \
    busybox \
    btrfs-progs \
    ca-certificates \
    ccache \
    clang \
    colorized-logs \
    coreutils \
    cpio \
    crossbuild-essential-arm64 \
    cryptsetup \
    curl \
    debian-archive-keyring \
    debian-keyring \
    debootstrap \
    device-tree-compiler \
    dialog \
    dirmngr \
    distcc \
    dosfstools \
    dwarves \
    e2fsprogs \
    expect \
    f2fs-tools \
    fakeroot \
    fdisk \
    file \
    flex \
    g++-aarch64-linux-gnu \
    g++-arm-linux-gnueabihf \
    gawk \
    gcc \
    gcc-aarch64-linux-gnu \
    gcc-arm-linux-gnueabi \
    gcc-arm-linux-gnueabihf \
    gdisk \
    git \
    gnupg \
    gzip \
    htop \
    imagemagick \
    jq \
    kmod \
    lib32ncurses-dev \
    lib32stdc++6 \
    libbison-dev \
    libc6-amd64-cross \
    libc6-dev-armhf-cross \
    libc6-i386 \
    libcrypto++-dev \
    libelf-dev \
    libfdt-dev \
    libffi-dev \
    libfile-fcntllock-perl \
    libfl-dev \
    libfuse-dev \
    libgcc-12-dev-arm64-cross \
    libglib2.0-dev \
    libgmp3-dev \
    libgnutls28-dev \
    liblz4-tool \
    libmpc-dev \
    libncurses-dev \
    libncurses5 \
    libncurses5-dev \
    libncursesw5-dev \
    libpython2.7-dev \
    libpython3-dev \
    libssl-dev \
    libtool \
    libtool-bin \
    libusb-1.0-0-dev \
    libxml-simple-perl \
    libxml2-dev \
    libxslt1-dev \
    linux-base \
    lld \
    llvm \
    locales \
    lsb-release \
    lsof \
    lz4 \
    lzma \
    lzop \
    make \
    mercurial \
    mtools \
    ncurses-base \
    ncurses-term \
    net-tools \
    nfs-kernel-server \
    openssl \
    p7zip \
    p7zip-full \
    parallel \
    parted \
    patch \
    patchutils \
    pbzip2 \
    pigz \
    pixz \
    pkg-config \
    pv \
    python-is-python3 \
    python2 \
    python2-dev \
    python3 \
    python3-dev \
    python3-distutils \
    python3-pip \
    python3-pyelftools \
    python3-setuptools \
    python3-venv \
    qemu-user-static \
    rar \
    rdfind \
    rename \
    ripgrep \
    rsync \
    sed \
    software-properties-common \
    squashfs-tools \
    sudo \
    swig \
    systemd \
    tar \
    tree \
    u-boot-tools \
    udev \
    unzip \
    util-linux \
    uuid \
    uuid-dev \
    uuid-runtime \
    vim \
    wget \
    whiptail \
    xfsprogs \
    xsltproc \
    xxd \
    xz-utils \
    zip \
    zlib1g-dev \
    zstd \
    binwalk

RUN apt-get update && apt-get install -y lrzsz tmux rsync openssh-client openssh-server git-lfs

# 设置语言环境 (避免 locale 警告)
RUN locale-gen en_US.UTF-8 && update-locale

# 创建非 root 用户 (Armbian 推荐不使用 root 构建)
RUN useradd -m -s /bin/bash builder && \
    echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder && \
    chmod 0440 /etc/sudoers.d/builder

# 设置工作目录
WORKDIR /home/builder/

COPY pip.conf /home/builder/.pip/
