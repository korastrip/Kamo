# kamo command line tool.
# Everything except main.m goes into KamoCLICore so the test suite can link it.
file(GLOB_RECURSE cli_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.m")
list(FILTER cli_sources EXCLUDE REGEX "/main\\.m$")
if(NOT cli_sources)
  set(cli_sources "${PROJECT_BINARY_DIR}/kamo_empty_cli.c")
  file(WRITE "${cli_sources}" "void kamo_empty_cli(void) {}\n")
endif()

add_library(KamoCLICore STATIC ${cli_sources})
target_include_directories(KamoCLICore PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(KamoCLICore PUBLIC KamoPlatform)

if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/main.m")
  add_executable(kamo main.m)
  target_link_libraries(kamo PRIVATE KamoCLICore)
  install(TARGETS kamo RUNTIME DESTINATION bin)
endif()
