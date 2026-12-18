include_guard(GLOBAL)

set(KAMO_ALL_MODULES "" CACHE INTERNAL "")

# kamo_add_module(<Name> [DEPENDS <Kamo modules>...] [LINK <other libraries>...])
#
# Builds Sources/<Name>/*.m into a static library. Sources are globbed with
# CONFIGURE_DEPENDS, so adding a file never requires editing CMake.
function(kamo_add_module name)
  cmake_parse_arguments(ARG "" "" "DEPENDS;LINK" ${ARGN})

  set(dir "${PROJECT_SOURCE_DIR}/Sources/${name}")
  file(GLOB_RECURSE sources CONFIGURE_DEPENDS "${dir}/*.m" "${dir}/*.c")
  file(GLOB_RECURSE headers CONFIGURE_DEPENDS "${dir}/*.h")

  if(NOT sources)
    # A module with only headers so far still has to be linkable.
    set(sources "${PROJECT_BINARY_DIR}/kamo_empty_${name}.c")
    file(WRITE "${sources}" "void kamo_empty_${name}(void) {}\n")
  endif()

  add_library(${name} STATIC ${sources} ${headers})
  add_library(Kamo::${name} ALIAS ${name})

  target_include_directories(${name} PUBLIC
    $<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/Sources>
    $<INSTALL_INTERFACE:include>)
  target_link_libraries(${name} PUBLIC KamoPlatform ${ARG_DEPENDS} ${ARG_LINK})
  set_target_properties(${name} PROPERTIES
    POSITION_INDEPENDENT_CODE ON
    KAMO_PUBLIC_HEADERS "${headers}")

  set(KAMO_ALL_MODULES ${KAMO_ALL_MODULES} ${name} CACHE INTERNAL "")
endfunction()

# kamo_add_test(<Module>)
#
# Builds Tests/<Module>/*.m plus the shared test runner into <Module>Tests and
# registers it with CTest.
function(kamo_add_test module)
  set(dir "${PROJECT_SOURCE_DIR}/Tests/${module}")
  file(GLOB_RECURSE sources CONFIGURE_DEPENDS "${dir}/*.m")
  if(NOT sources)
    return()
  endif()

  set(target ${module}Tests)
  add_executable(${target} ${sources})
  target_link_libraries(${target} PRIVATE ${module} KamoTestSupport)
  add_test(NAME ${target} COMMAND ${target})
  set_tests_properties(${target} PROPERTIES
    WORKING_DIRECTORY "${dir}"
    TIMEOUT 120)
endfunction()
