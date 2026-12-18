#!/usr/bin/env bash
# Build a target and run it if it is a test suite, on macOS and/or Linux.
#
#   scripts/check.sh <name> <target> [mac|linux|both]
#
# <name> isolates the build directory (build/mac-<name>, build/linux-<name>) so
# several people (or agents) can build at the same time without clashing.
# Linux builds run in the kamo-toolchain Docker image
# (docker build -f docker/toolchain.Dockerfile -t kamo-toolchain docker).
set -euo pipefail

name="${1:?usage: scripts/check.sh <name> <target> [mac|linux|both]}"
target="${2:?usage: scripts/check.sh <name> <target> [mac|linux|both]}"
where="${3:-both}"
root="$(cd "$(dirname "$0")/.." && pwd)"

run_suite() {
  local dir="$1"
  if [[ "$target" == *Tests ]]; then
    echo "--- running $target"
    (cd "$root/Tests/${target%Tests}" 2>/dev/null || cd "$root"; "$dir/Tests/$target")
  fi
}

if [[ "$where" == mac || "$where" == both ]]; then
  echo "=== macOS: $target"
  dir="$root/build/mac-$name"
  cmake -S "$root" -B "$dir" -G Ninja -DCMAKE_BUILD_TYPE=Debug >/dev/null
  cmake --build "$dir" --target "$target"
  run_suite "$dir"
fi

if [[ "$where" == linux || "$where" == both ]]; then
  echo "=== Linux: $target"
  docker run --rm -v "$root":/src -w /src kamo-toolchain bash -c "
    set -euo pipefail
    cmake -S /src -B /src/build/linux-$name -G Ninja -DCMAKE_BUILD_TYPE=Debug >/dev/null
    cmake --build /src/build/linux-$name --target $target
    if [[ '$target' == *Tests ]]; then
      echo '--- running $target'
      cd /src/Tests/${target%Tests} 2>/dev/null || cd /src
      /src/build/linux-$name/Tests/$target
    fi"
fi
