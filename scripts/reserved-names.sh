#!/usr/bin/env bash
# Lists the PascalCase names an application class (make:model, make:controller...)
# or KamoHTML component (make:component) cannot take, because <Kamo/Kamo.h>
# already declares something with that name (Foundation, CoreServices on macOS,
# GNUstep and libobjc2 on Linux, KamoHTML tags...).
#
#   scripts/reserved-names.sh            # this machine
#   scripts/reserved-names.sh linux      # in the kamo-toolchain Docker image
#
# Every PascalCase identifier of the preprocessed umbrella header is tried as a
# model class and as a component function; the ones that do not compile
# cleanly (-Werror: an ObjC class named like a C function only warns, then is
# a root class) are printed, one per line, with the classes the Objective-C
# runtime already has once Foundation is loaded (a second class with the same
# name compiles, but NSClassFromString may return the other one). Names with
# the Kamo prefix are left out: kamo refuses them all.
# Sources/kamo-cli/KamoCLIReservedNames.m holds the union of both platforms.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

if [[ "${1:-}" == linux ]]; then
  exec docker run --rm -v "$root":/src -w /src kamo-toolchain bash /src/scripts/reserved-names.sh
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

flags=(-I"$root/Sources" -std=gnu17 -fobjc-arc -fblocks -fobjc-exceptions)
if [[ "$(uname)" == Darwin ]]; then
  openssl="$(brew --prefix openssl@3 2>/dev/null || true)"
  [[ -n "$openssl" ]] && flags+=(-isystem "$openssl/include")
  libs=(-framework Foundation)
else
  read -r -a gnustep <<<"$(gnustep-config --objc-flags)"
  for flag in "${gnustep[@]}"; do
    [[ "$flag" =~ ^-(MMD|MP|g|O[0-9s]?)$ ]] || flags+=("$flag")
  done
  read -r -a libs <<<"$(gnustep-config --base-libs)"
fi
cc="${CC:-clang}"

printf '#import <Kamo/Kamo.h>\n' >"$work/pch.h"
"$cc" "${flags[@]}" -x objective-c-header "$work/pch.h" -o "$work/pch.h.pch"
"$cc" "${flags[@]}" -x objective-c -E "$work/pch.h" -o "$work/kamo.i"
grep -oE '\b[A-Z][a-z]+([A-Z][a-z0-9]+)*\b' "$work/kamo.i" | sort -u >"$work/names"

try() {
  local name="$1" work="$2"
  shift 2
  printf '@interface %s : KamoModel\n@property (nonatomic, strong, nullable) NSNumber *id;\n@end\n@implementation %s\n+ (NSString *)tableName { return @"x"; }\n@end\n' \
    "$name" "$name" >"$work/m_$name.m"
  printf 'KamoNode *%s(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body);\nKamoNode *%s(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body) { return nil; }\n' \
    "$name" "$name" >"$work/c_$name.m"
  for file in "$work/m_$name.m" "$work/c_$name.m"; do
    if ! "$CC_FOR_TRY" "$@" -x objective-c -include-pch "$work/pch.h.pch" -fsyntax-only -Werror "$file" 2>/dev/null; then
      echo "$name"
      return
    fi
  done
}
export -f try
export CC_FOR_TRY="$cc"

cat >"$work/classes.m" <<'EOF'
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
int main(void) {
    @autoreleasepool {
        unsigned int count = 0;
        Class *classes = objc_copyClassList(&count);
        for (unsigned int i = 0; i < count; i++) printf("%s\n", class_getName(classes[i]));
        free(classes);
    }
    return 0;
}
EOF
"$cc" "${flags[@]}" -x objective-c "$work/classes.m" "${libs[@]}" -o "$work/classes"

{
  xargs -P "$(getconf _NPROCESSORS_ONLN)" -I{} bash -c 'try "$@"' _ {} "$work" "${flags[@]}" <"$work/names"
  "$work/classes" | grep -E '^[A-Z][a-z]+([A-Z][a-z0-9]+)*$' || true
} | grep -v '^Kamo[A-Z]' | sort -u
