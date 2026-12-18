FROM debian:trixie

ARG LIBOBJC2_REF=v2.2.1
ARG LIBDISPATCH_REF=swift-6.0.3-RELEASE
ARG GNUSTEP_MAKE_REF=make-2_9_3
ARG GNUSTEP_BASE_REF=base-1_31_1

ENV DEBIAN_FRONTEND=noninteractive \
    CC=clang \
    CXX=clang++

RUN apt-get update && apt-get install -y --no-install-recommends \
        clang lld cmake ninja-build make git ca-certificates pkg-config \
        libffi-dev libxml2-dev libxslt1-dev libgnutls28-dev libicu-dev \
        libsqlite3-dev libssl-dev zlib1g-dev libcurl4-openssl-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build

RUN git clone --depth 1 --branch ${LIBOBJC2_REF} --recurse-submodules https://github.com/gnustep/libobjc2.git \
    && cmake -S libobjc2 -B libobjc2/build -G Ninja -DCMAKE_BUILD_TYPE=Release -DTESTS=OFF \
    && ninja -C libobjc2/build install \
    && ldconfig

RUN git clone --depth 1 --branch ${LIBDISPATCH_REF} https://github.com/swiftlang/swift-corelibs-libdispatch.git \
    && cmake -S swift-corelibs-libdispatch -B swift-corelibs-libdispatch/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_FLAGS="-Wno-error=cast-function-type-mismatch" \
        -DCMAKE_CXX_FLAGS="-Wno-error=cast-function-type-mismatch" \
        -DBUILD_TESTING=OFF \
        -DINSTALL_PRIVATE_HEADERS=YES \
        -DBlocksRuntime_INCLUDE_DIR=/usr/local/include \
        -DBlocksRuntime_LIBRARIES=/usr/local/lib/libobjc.so \
    && ninja -C swift-corelibs-libdispatch/build install \
    && ldconfig

RUN git clone --depth 1 --branch ${GNUSTEP_MAKE_REF} https://github.com/gnustep/tools-make.git \
    && cd tools-make \
    && ./configure --with-library-combo=ng-gnu-gnu --with-runtime-abi=gnustep-2.2 \
    && make install

RUN git clone --depth 1 --branch ${GNUSTEP_BASE_REF} https://github.com/gnustep/libs-base.git \
    && cd libs-base \
    && . /usr/local/share/GNUstep/Makefiles/GNUstep.sh \
    && ./configure \
    && make -j"$(nproc)" \
    && make install \
    && ldconfig

RUN rm -rf /build
WORKDIR /src
