include_guard(GLOBAL)

include(GNUInstallDirs)
include(CMakePackageConfigHelpers)

install(TARGETS KamoPlatform Kamo ${KAMO_ALL_MODULES}
  EXPORT KamoTargets
  ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
  LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
  INCLUDES DESTINATION include)

foreach(module IN LISTS KAMO_ALL_MODULES ITEMS Kamo)
  install(DIRECTORY "${PROJECT_SOURCE_DIR}/Sources/${module}/"
    DESTINATION include/${module}
    FILES_MATCHING PATTERN "*.h"
    PATTERN "*Internal.h" EXCLUDE
    PATTERN "*Private.h" EXCLUDE)
endforeach()

install(EXPORT KamoTargets
  NAMESPACE Kamo::
  DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Kamo)

configure_package_config_file(
  "${PROJECT_SOURCE_DIR}/cmake/KamoConfig.cmake.in"
  "${PROJECT_BINARY_DIR}/KamoConfig.cmake"
  INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Kamo)

write_basic_package_version_file(
  "${PROJECT_BINARY_DIR}/KamoConfigVersion.cmake"
  COMPATIBILITY SameMinorVersion)

install(FILES
  "${PROJECT_BINARY_DIR}/KamoConfig.cmake"
  "${PROJECT_BINARY_DIR}/KamoConfigVersion.cmake"
  DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/Kamo)
