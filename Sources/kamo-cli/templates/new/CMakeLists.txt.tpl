cmake_minimum_required(VERSION 3.24)

project(%{name} LANGUAGES C OBJC)

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Debug)
endif()

# Where Kamo comes from, in this order:
#   1. a local checkout, when KAMO_PATH is set: cmake -DKAMO_PATH=/path/to/Kamo ...
#   2. an installed package (find_package, e.g. under /usr/local/lib/cmake/Kamo)
#   3. a copy fetched from GitHub at configure time (tag or branch KAMO_GIT_REF)
set(KAMO_PATH "%{kamoPath}" CACHE STRING "Local Kamo checkout (absolute, or relative to this file); empty to use an installed or fetched Kamo")
set(KAMO_GIT_REF "%{kamoRef}" CACHE STRING "Kamo tag or branch fetched when neither is available")

if(KAMO_PATH)
  get_filename_component(kamo_path "${KAMO_PATH}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
  if(NOT EXISTS "${kamo_path}/CMakeLists.txt")
    message(FATAL_ERROR "KAMO_PATH=${KAMO_PATH} is not a Kamo checkout (${kamo_path}/CMakeLists.txt is missing)")
  endif()
  message(STATUS "Kamo: local checkout ${kamo_path}")
  set(KAMO_BUILD_TESTS OFF)
  set(KAMO_BUILD_CLI OFF)
  add_subdirectory("${kamo_path}" "${CMAKE_BINARY_DIR}/_kamo" EXCLUDE_FROM_ALL)
else()
  find_package(Kamo CONFIG QUIET)
  if(Kamo_FOUND)
    message(STATUS "Kamo: installed package in ${Kamo_DIR}")
  else()
    message(STATUS "Kamo: fetching https://github.com/korastrip/Kamo (${KAMO_GIT_REF})")
    set(KAMO_BUILD_TESTS OFF)
    set(KAMO_BUILD_CLI OFF)
    include(FetchContent)
    FetchContent_Declare(kamo
      GIT_REPOSITORY https://github.com/korastrip/Kamo.git
      GIT_TAG        ${KAMO_GIT_REF}
      GIT_SHALLOW    TRUE)
    FetchContent_MakeAvailable(kamo)
  endif()
endif()

# Every .m of the app is compiled straight into the executable: controllers are
# looked up by name and migrations/seeders are discovered at runtime, so they
# must not sit in a static library the linker could drop.
file(GLOB_RECURSE app_sources CONFIGURE_DEPENDS
  "${CMAKE_CURRENT_SOURCE_DIR}/start/*.m"
  "${CMAKE_CURRENT_SOURCE_DIR}/app/*.m"
  "${CMAKE_CURRENT_SOURCE_DIR}/database/*.m")

add_executable(${PROJECT_NAME} main.m ${app_sources})
target_include_directories(${PROJECT_NAME} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(${PROJECT_NAME} PRIVATE Kamo::Kamo)

# Editors using clangd (Zed, VS Code...) look for compile_commands.json at the
# project root: point it at the debug build's (build/debug, as `kamo serve`
# uses) when that build sits inside the project. A relative link, refreshed at
# each configure; a real file there is left alone, and a link that cannot be
# made does not fail the build.
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  file(RELATIVE_PATH compile_commands "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_BINARY_DIR}/compile_commands.json")
  set(compile_commands_link "${CMAKE_CURRENT_SOURCE_DIR}/compile_commands.json")
  if(NOT compile_commands MATCHES "^(\\.\\./|compile_commands\\.json$)"
     AND (IS_SYMLINK "${compile_commands_link}" OR NOT EXISTS "${compile_commands_link}"))
    file(REMOVE "${compile_commands_link}")
    file(CREATE_LINK "${compile_commands}" "${compile_commands_link}" RESULT compile_commands_result SYMBOLIC)
  endif()
endif()
