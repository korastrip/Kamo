# syntax=docker/dockerfile:1
#
# Production image for %{name}.
#
#   docker build -t %{name} .
#   docker run --rm --env-file .env.production -v %{name}-data:/data %{name} /app/%{name} migration:run
#   docker run -d --env-file .env.production -p 127.0.0.1:3333:3333 -v %{name}-data:/data %{name}
#
# .env.production holds at least APP_KEY (kamo key:generate --show).
#
# The first stage builds the Objective-C toolchain for Linux (clang, libobjc2,
# libdispatch, GNUstep Base), which takes a while. To reuse an image that
# already has it (e.g. the kamo-toolchain image from the Kamo repository):
#
#   docker build --build-arg KAMO_TOOLCHAIN=kamo-toolchain -t %{name} .

ARG KAMO_TOOLCHAIN=toolchain

FROM debian:trixie AS toolchain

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

FROM ${KAMO_TOOLCHAIN} AS build

# Kamo is fetched from GitHub (KAMO_GIT_REF in CMakeLists.txt): the local
# checkout used in development does not exist in the image. To build against a
# copy inside the build context instead (e.g. vendor/Kamo):
#   docker build --build-arg KAMO_PATH=/src/vendor/Kamo -t %{name} .
ARG KAMO_PATH=

WORKDIR /src
COPY . .
RUN cmake -S . -B /tmp/build -G Ninja -DCMAKE_BUILD_TYPE=Release "-DKAMO_PATH=${KAMO_PATH}" \
    && cmake --build /tmp/build --target %{name} \
    && install -D -m 755 /tmp/build/%{name} /out/%{name}

FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates tzdata libffi8 libxml2 libxslt1.1 libgnutls30t64 libicu76 \
        libcurl4t64 libsqlite3-0 libssl3t64 zlib1g libstdc++6 \
    && rm -rf /var/lib/apt/lists/*

# libobjc2, libdispatch and GNUstep Base live in /usr/local in the toolchain.
COPY --from=build /usr/local/lib/ /usr/local/lib/
COPY --from=build /usr/local/etc/GNUstep/ /usr/local/etc/GNUstep/
RUN rm -rf /usr/local/lib/pkgconfig && ldconfig \
    && useradd --system --create-home --home-dir /app kamo \
    && mkdir -p /data && chown kamo /data

WORKDIR /app
COPY --from=build /out/%{name} /app/%{name}
COPY --chown=kamo resources/ /app/resources/
COPY --chown=kamo public/ /app/public/

ENV KAMO_ENV=production \
    APP_DEBUG=false \
    HOST=0.0.0.0 \
    PORT=3333 \
    DB_PATH=/data/app.sqlite3 \
    SESSION_FILE_PATH=/data/sessions

USER kamo
VOLUME /data
EXPOSE 3333

CMD ["/app/%{name}", "serve"]
