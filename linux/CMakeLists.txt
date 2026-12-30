# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "reveric")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "ai.reveric$<$<CONFIG:Debug>:.debug>")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Encoding uses the FFmpegKit libraries. Playback keeps MDK's own libffmpeg.
set(FFMPEG_KIT_BUNDLE "${CMAKE_BINARY_DIR}/ffmpeg-kit-linux")
execute_process(
  COMMAND python3 "${CMAKE_CURRENT_SOURCE_DIR}/ffmpeg/complete_kit.py"
          --output "${FFMPEG_KIT_BUNDLE}"
          --cache "${CMAKE_CURRENT_SOURCE_DIR}/ffmpeg/.cache"
  RESULT_VARIABLE FFMPEG_KIT_RESULT
)
if(NOT FFMPEG_KIT_RESULT EQUAL 0)
  message(FATAL_ERROR "linux/ffmpeg/complete_kit.py failed (${FFMPEG_KIT_RESULT})")
endif()
set(ENV{FFMPEGKIT_LOCAL_DIR} "${FFMPEG_KIT_BUNDLE}")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

# Resolve the encoder against FFmpegKit, independently of the MDK playback libraries.
add_library(reveric_video SHARED
  "../lib/shared/services/compose/video_encoder.c"
  "ffmpeg/hardware_encoder.c")
target_include_directories(reveric_video PRIVATE "${FFMPEG_KIT_BUNDLE}/include")
set_target_properties(reveric_video PROPERTIES
  C_VISIBILITY_PRESET hidden
  INSTALL_RPATH "$ORIGIN")
foreach(lib avformat avcodec avutil swscale)
  target_link_libraries(reveric_video PRIVATE "${FFMPEG_KIT_BUNDLE}/lib/lib${lib}.so")
endforeach()


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS reveric_video LIBRARY DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

# Ship the same compiler as the Flutter engine used by this build.
get_directory_property(COMPOSE_SDK DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_ROOT)
get_directory_property(COMPOSE_PLATFORM DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_TARGET_PLATFORM)
install(PROGRAMS "${COMPOSE_SDK}/bin/cache/artifacts/engine/${COMPOSE_PLATFORM}/impellerc"
  DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)

set(BOB_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/director/embed_bob.py")
set(BOB_LICENSE "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/director/bob.LICENSE")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${BOB_SCRIPT}" "${BOB_LICENSE}")
execute_process(
  COMMAND python3 "${BOB_SCRIPT}" linux-x86_64 "${CMAKE_BINARY_DIR}/bob"
  RESULT_VARIABLE BOB_RESULT)
if(NOT "${BOB_RESULT}" STREQUAL "0")
  message(FATAL_ERROR "Bob preparation failed: ${BOB_RESULT}")
endif()
install(DIRECTORY "${CMAKE_BINARY_DIR}/bob/" DESTINATION "${CMAKE_INSTALL_PREFIX}/bob"
  USE_SOURCE_PERMISSIONS COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  # install(FILES) follows symlinks. The FFmpeg soname links must stay links,
  # or each library is written out once per name.
  if(IS_SYMLINK "${bundled_library}")
    get_filename_component(bundled_library_name "${bundled_library}" NAME)
    file(READ_SYMLINK "${bundled_library}" bundled_library_target)
    install(CODE "
      file(MAKE_DIRECTORY \"${INSTALL_BUNDLE_LIB_DIR}\")
      execute_process(COMMAND ln -sfn \"${bundled_library_target}\" \"${INSTALL_BUNDLE_LIB_DIR}/${bundled_library_name}\")
    " COMPONENT Runtime)
  else()
    install(FILES "${bundled_library}"
      DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
      COMPONENT Runtime)
  endif()
endforeach(bundled_library)

install(DIRECTORY "${FFMPEG_KIT_BUNDLE}/LICENSES/"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/licenses/ffmpeg_kit_flutter_new"
  COMPONENT Runtime)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()
