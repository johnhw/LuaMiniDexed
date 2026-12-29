# The MiniDexed build and test image: for other developers and users, not our own work (docker/README.md).
#
# Built from the repository's root, which is the context, by docker/mdx (or by hand):
#   docker build -f docker/Dockerfile -t minidexed .
# Dockerfile.dockerignore lets in only docker/ and the two scripts that say which toolchains to fetch: the
# source comes later, as a volume, so a change to it rebuilds nothing here.
#
# Ubuntu 24.04: its QEMU is 8.2 (tools/check-setup.sh: 6.2 boots the kernel and prints nothing); its Node is
# 18, and the patch editor's tests want 20 or newer, so Node comes from nodejs.org, checked by its sum.

FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
	make gcc g++ gcc-multilib git python3 python3-serial gzip xz-utils curl wget ca-certificates \
	texinfo dosfstools mtools fdisk zip unzip valgrind qemu-system-arm \
	file bsdextrautils iproute2 iputils-ping procps less \
	&& rm -rf /var/lib/apt/lists/*

# Node 22 (the patch editor's tests: node --test)
ARG NODE_VERSION=22.12.0
RUN set -e; a=$(uname -m | sed 's/x86_64/x64/;s/aarch64/arm64/'); f=node-v$NODE_VERSION-linux-$a.tar.xz; \
	cd /tmp && curl -fsSLO https://nodejs.org/dist/v$NODE_VERSION/$f && curl -fsSLO https://nodejs.org/dist/v$NODE_VERSION/SHASUMS256.txt && \
	grep " $f\$" SHASUMS256.txt | sha256sum -c - && tar -xJf $f -C /usr/local --strip-components=1 && rm -f $f SHASUMS256.txt && node --version

# The Arm toolchains and clang-tidy, at the versions tools/toolchain.sh and tools/lint.sh name (about 1 GB)
ENV TOOLCHAIN_DIR=/opt/toolchains
COPY tools/toolchain.sh tools/lint.sh /opt/mdx-fetch/tools/
RUN bash -c '. /opt/mdx-fetch/tools/toolchain.sh && fetch_toolchain aarch64-none-elf && fetch_toolchain arm-none-eabi' && \
	bash /opt/mdx-fetch/tools/lint.sh --fetch && rm -rf /opt/mdx-fetch

# The CLI. /src: the source, read-only (a volume; or none, and a clone of MDX_REPO). /work: the build clone and
# the downloads, kept between runs (a named volume). /out: what is made, for the host
COPY docker/mdx.py /usr/local/bin/mdx
RUN chmod +x /usr/local/bin/mdx && \
	git config --system --add safe.directory '*' && git config --system protocol.file.allow always
ENV PATH=/usr/sbin:/sbin:$PATH MDX_WORK=/work MDX_OUT=/out MDX_SRC=/src HOME=/work/home
WORKDIR /work
ENTRYPOINT ["mdx"]
CMD ["help"]
