FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y \
	autoconf \
	automake \
	bc \
	binutils-aarch64-linux-gnu \
	bison \
	bsdmainutils \
	build-essential \
	ca-certificates \
	clang \
	clang-tools \
	cmake \
	cpio \
	curl \
	debian-archive-keyring \
	device-tree-compiler \
	dosfstools \
	dwarves \
	e2fsprogs \
	fakechroot \
	fakeroot \
	file \
	flex \
	g++ \
	gcc \
	gcc-aarch64-linux-gnu \
	gdb \
	gdisk \
	git \
	kmod \
	libelf-dev \
	libgnutls28-dev \
	libncurses-dev \
	libssl-dev \
	libtool \
	make \
	mmdebstrap \
	mtools  \
	parted \
	perl \
	pkg-config \
	python3-dev \
	python3-pyelftools \
	python3-setuptools \
	qemu-user-static \
	rsync \
	swig \
	uuid-runtime \
	u-boot-tools \
	udev \
	wget \
	xxd \
	xz-utils \
	zstd

WORKDIR /build-framework

CMD ["/bin/bash"]
