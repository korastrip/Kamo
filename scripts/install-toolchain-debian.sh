#!/usr/bin/env bash
# Installs the Objective-C toolchain Kamo needs on Debian 13 / Ubuntu 24.04+:
# clang, libobjc2 (modern runtime: ARC, blocks), libdispatch (GCD) and GNUstep
# Base (Foundation), all built from source into /usr/local.
#
# Debian's own gnustep packages are built with GCC's runtime, which has no ARC
# and no blocks, so they cannot be used. This is the same recipe as
# docker/toolchain.Dockerfile.
#
#   sudo scripts/install-toolchain-debian.sh
set -euo pipefail

LIBOBJC2_REF="${LIBOBJC2_REF:-v2.2.1}"
LIBDISPATCH_REF="${LIBDISPATCH_REF:-swift-6.0.3-RELEASE}"
GNUSTEP_MAKE_REF="${GNUSTEP_MAKE_REF:-make-2_9_3}"
GNUSTEP_BASE_REF="${GNUSTEP_BASE_REF:-base-1_31_1}"

if [[ $EUID -ne 0 ]]; then
  echo "run as root (sudo $0)" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive CC=clang CXX=clang++

apt-get update
apt-get install -y --no-install-recommends \
  clang lld cmake ninja-build make git ca-certificates pkg-config \
  libffi-dev libxml2-dev libxslt1-dev libgnutls28-dev libicu-dev \
  libsqlite3-dev libssl-dev zlib1g-dev libcurl4-openssl-dev

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

git clone --depth 1 --branch "$LIBOBJC2_REF" --recurse-submodules https://github.com/gnustep/libobjc2.git
cmake -S libobjc2 -B libobjc2/build -G Ninja -DCMAKE_BUILD_TYPE=Release -DTESTS=OFF
ninja -C libobjc2/build install
ldconfig

git clone --depth 1 --branch "$LIBDISPATCH_REF" https://github.com/swiftlang/swift-corelibs-libdispatch.git
cmake -S swift-corelibs-libdispatch -B swift-corelibs-libdispatch/build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-Wno-error=cast-function-type-mismatch" \
  -DCMAKE_CXX_FLAGS="-Wno-error=cast-function-type-mismatch" \
  -DBUILD_TESTING=OFF \
  -DINSTALL_PRIVATE_HEADERS=YES \
  -DBlocksRuntime_INCLUDE_DIR=/usr/local/include \
  -DBlocksRuntime_LIBRARIES=/usr/local/lib/libobjc.so
ninja -C swift-corelibs-libdispatch/build install
ldconfig

git clone --depth 1 --branch "$GNUSTEP_MAKE_REF" https://github.com/gnustep/tools-make.git
(cd tools-make && ./configure --with-library-combo=ng-gnu-gnu --with-runtime-abi=gnustep-2.2 && make install)

git clone --depth 1 --branch "$GNUSTEP_BASE_REF" https://github.com/gnustep/libs-base.git
(
  cd libs-base
  set +u   # GNUstep.sh reads unset variables
  . /usr/local/share/GNUstep/Makefiles/GNUstep.sh
  set -u
  ./configure
  make -j"$(nproc)"
  make install
)
ldconfig

echo "Toolchain installed in /usr/local ($(clang --version | head -1))."
