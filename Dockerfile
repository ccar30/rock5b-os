FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Dependencies needed by the build-framework scripts.
#   toolchain:   gcc, libc6-dev, make, gcc/binutils-aarch64-linux-gnu (the
#                native compiler on arm64 hosts, a cross compiler on x86_64)
#   kernel:      bc bison flex kmod libelf-dev libssl-dev pkg-config;
#                libncurses-dev only for an interactive "make menuconfig"
#   U-Boot:      python3-dev python3-setuptools swig (pylibfdt for binman),
#                python3-pyelftools (binman), libgnutls28-dev (mkeficapsule),
#                libssl-dev (mkimage); device-tree-compiler for fdtoverlay
#   rootfs:      mmdebstrap debian-archive-keyring, arch-test (mmdebstrap
#                needs it on x86_64 hosts), gpg (mmdebstrap's signed-by check)
#   image:       dosfstools e2fsprogs gdisk mtools rsync uuid-runtime xz-utils zstd
#   downloads:   ca-certificates curl git
RUN apt-get update && apt-get install -y --no-install-recommends \
	arch-test \
	bc \
	binutils-aarch64-linux-gnu \
	bison \
	ca-certificates \
	curl \
	debian-archive-keyring \
	device-tree-compiler \
	dosfstools \
	e2fsprogs \
	flex \
	gcc \
	gcc-aarch64-linux-gnu \
	gdisk \
	git \
	gpg \
	kmod \
	libc6-dev \
	libelf-dev \
	libgnutls28-dev \
	libncurses-dev \
	libssl-dev \
	make \
	mmdebstrap \
	mtools \
	perl \
	pkg-config \
	python3-dev \
	python3-pyelftools \
	python3-setuptools \
	rsync \
	swig \
	uuid-runtime \
	xz-utils \
	zstd \
	&& rm -rf /var/lib/apt/lists/*

WORKDIR /build-framework

CMD ["/bin/bash"]
