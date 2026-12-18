cmake_minimum_required(VERSION 3.24)

project(%{name} LANGUAGES C OBJC)

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Debug)
endif()

# Where Kamo comes from, in this order:
#   1. an installed package (find_package, e.g. under /usr/local/lib/cmake/Kamo)
#   2. a local checkout:      cmake -DKAMO_PATH=/path/to/Kamo ...
#   3. a copy fetched from GitHub at configure time (tag or branch KAMO_GIT_REF)
set(KAMO_PATH "%{kamoPath}" CACHE PATH "Local Kamo checkout, used when Kamo is not installed")
set(KAMO_GIT_REF "%{kamoRef}" CACHE STRING "Kamo tag or branch fetched when neither is available")

find_package(Kamo CONFIG QUIET)
if(Kamo_FOUND)
  message(STATUS "Kamo: installed package in ${Kamo_DIR}")
else()
  set(KAMO_BUILD_TESTS OFF)
  set(KAMO_BUILD_CLI OFF)
  set(KAMO_BUILD_EXAMPLES OFF)
  if(KAMO_PATH AND EXISTS "${KAMO_PATH}/CMakeLists.txt")
    message(STATUS "Kamo: local checkout ${KAMO_PATH}")
    add_subdirectory("${KAMO_PATH}" "${CMAKE_BINARY_DIR}/_kamo" EXCLUDE_FROM_ALL)
  else()
    message(STATUS "Kamo: fetching https://github.com/korastrip/Kamo (${KAMO_GIT_REF})")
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
