# kamo command line tool.
# Everything except main.m goes into KamoCLICore so the test suite can link it.
file(GLOB_RECURSE cli_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.m")
list(FILTER cli_sources EXCLUDE REGEX "/main\\.m$")
list(FILTER cli_sources EXCLUDE REGEX "/templates/")

# Project templates (templates/**/*.tpl) are embedded in the binary so an
# installed `kamo` works from anywhere. They are regenerated when they change.
file(GLOB_RECURSE cli_templates CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/templates/*")
set(cli_template_data "${CMAKE_CURRENT_BINARY_DIR}/KamoCLITemplateData.c")
add_custom_command(
  OUTPUT "${cli_template_data}"
  COMMAND ${CMAKE_COMMAND}
    "-DTEMPLATE_DIR=${CMAKE_CURRENT_SOURCE_DIR}/templates"
    "-DOUTPUT=${cli_template_data}"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/EmbedTemplates.cmake"
  DEPENDS ${cli_templates} "${CMAKE_CURRENT_SOURCE_DIR}/cmake/EmbedTemplates.cmake"
  COMMENT "Embedding kamo project templates"
  VERBATIM)

# KamoTerminal (Foundation only) is shared with application commands; the CLI
# compiles it directly instead of linking the framework.
set(cli_terminal "${PROJECT_SOURCE_DIR}/Sources/KamoCore/KamoTerminal.m")

add_library(KamoCLICore STATIC ${cli_sources} "${cli_terminal}" "${cli_template_data}")
target_include_directories(KamoCLICore PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}" "${PROJECT_SOURCE_DIR}/Sources/KamoCore")
target_link_libraries(KamoCLICore PUBLIC KamoPlatform)
target_compile_definitions(KamoCLICore PRIVATE KAMO_CLI_VERSION="${PROJECT_VERSION}")

if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/main.m")
  add_executable(kamo main.m)
  target_link_libraries(kamo PRIVATE KamoCLICore)
  install(TARGETS kamo RUNTIME DESTINATION bin)
endif()
