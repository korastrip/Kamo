include_guard(GLOBAL)

# KamoPlatform is an INTERFACE target that carries every flag needed to build
# modern Objective-C (ARC, blocks, exceptions) against Foundation:
#   - macOS: Apple's Foundation framework
#   - Linux: GNUstep Base on top of libobjc2 + libdispatch

add_library(KamoPlatform INTERFACE)
add_library(Kamo::Platform ALIAS KamoPlatform)

set(_kamo_objc_common -fobjc-arc -fobjc-arc-exceptions -fblocks -fobjc-exceptions)

if(APPLE)
  target_compile_options(KamoPlatform INTERFACE
    "$<$<COMPILE_LANGUAGE:OBJC>:${_kamo_objc_common}>")
  target_link_libraries(KamoPlatform INTERFACE "-framework Foundation")
else()
  find_program(GNUSTEP_CONFIG gnustep-config REQUIRED)

  execute_process(COMMAND ${GNUSTEP_CONFIG} --objc-flags
    OUTPUT_VARIABLE _gs_objc_flags OUTPUT_STRIP_TRAILING_WHITESPACE)
  execute_process(COMMAND ${GNUSTEP_CONFIG} --base-libs
    OUTPUT_VARIABLE _gs_base_libs OUTPUT_STRIP_TRAILING_WHITESPACE)

  separate_arguments(_gs_objc_flags UNIX_COMMAND "${_gs_objc_flags}")
  separate_arguments(_gs_base_libs UNIX_COMMAND "${_gs_base_libs}")

  # gnustep-config adds dependency-file and optimisation flags that fight with
  # CMake's own handling; keep only what matters for the runtime and headers.
  list(FILTER _gs_objc_flags EXCLUDE REGEX "^-(MMD|MP|g|O[0-9s]?)$")

  target_compile_options(KamoPlatform INTERFACE
    "$<$<COMPILE_LANGUAGE:OBJC>:${_gs_objc_flags};${_kamo_objc_common}>")
  target_link_libraries(KamoPlatform INTERFACE ${_gs_base_libs} dispatch objc)

  find_package(Threads REQUIRED)
  target_link_libraries(KamoPlatform INTERFACE Threads::Threads)
endif()

# Warnings we want everywhere, on both platforms.
target_compile_options(KamoPlatform INTERFACE
  "$<$<COMPILE_LANGUAGE:OBJC>:-Wall;-Wno-unused-parameter;-Wno-unknown-pragmas>")

# OpenSSL (libcrypto) for KamoSecurity. Homebrew keeps it out of the default
# search path on macOS, so point CMake at it when the user did not.
if(APPLE AND NOT OPENSSL_ROOT_DIR)
  find_program(_kamo_brew brew)
  if(_kamo_brew)
    execute_process(COMMAND ${_kamo_brew} --prefix openssl@3
      OUTPUT_VARIABLE _kamo_openssl_prefix
      OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
    if(_kamo_openssl_prefix)
      set(OPENSSL_ROOT_DIR "${_kamo_openssl_prefix}" CACHE PATH "OpenSSL root")
    endif()
  endif()
endif()
