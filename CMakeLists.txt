cmake_minimum_required(VERSION 3.20)

project(Kamo
  VERSION 0.1.0
  DESCRIPTION "A small Adonis-like web framework written in Objective-C"
  LANGUAGES C OBJC)

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/cmake")

option(KAMO_BUILD_TESTS "Build the Kamo test suites" ON)
option(KAMO_BUILD_CLI "Build the kamo command line tool" ON)
option(KAMO_BUILD_EXAMPLES "Build the example applications" ON)

include(KamoPlatform)
include(KamoModules)

find_package(SQLite3 REQUIRED)
find_package(OpenSSL REQUIRED COMPONENTS Crypto)

# Every module is a static library whose sources are all the .m files in
# Sources/<Module>. Public headers live next to them and are imported as
# <Module/Header.h>. Dependencies are declared here and only here.
kamo_add_module(KamoHTTP)
kamo_add_module(KamoCore       DEPENDS KamoHTTP)
kamo_add_module(KamoView       DEPENDS KamoCore)
kamo_add_module(KamoSecurity   DEPENDS KamoCore LINK OpenSSL::Crypto)
kamo_add_module(KamoValidation DEPENDS KamoSecurity)
kamo_add_module(KamoORM        DEPENDS KamoCore LINK SQLite::SQLite3)
kamo_add_module(KamoHTML       DEPENDS KamoHTTP)

# Umbrella target: link Kamo::Kamo and #import <Kamo/Kamo.h> to get everything.
add_library(Kamo INTERFACE)
add_library(Kamo::Kamo ALIAS Kamo)
target_include_directories(Kamo INTERFACE
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/Sources>
  $<INSTALL_INTERFACE:include>)
target_link_libraries(Kamo INTERFACE
  KamoHTTP KamoCore KamoView KamoSecurity KamoValidation KamoORM KamoHTML)

if(KAMO_BUILD_CLI)
  add_subdirectory(Sources/kamo-cli)
endif()

if(KAMO_BUILD_TESTS)
  enable_testing()
  add_subdirectory(Tests)
endif()

if(KAMO_BUILD_EXAMPLES AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/Examples/CMakeLists.txt")
  add_subdirectory(Examples)
endif()

include(KamoInstall)
