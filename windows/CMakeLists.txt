# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(reveric LANGUAGES C CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "reveric")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  # Keep linker symbols outside runner/Release so the installer never includes PDBs.
  if(MSVC)
    target_compile_options(${TARGET} PRIVATE "$<$<CONFIG:Release>:/Zi>")
    get_target_property(target_type ${TARGET} TYPE)
    if(target_type STREQUAL "EXECUTABLE" OR target_type STREQUAL "SHARED_LIBRARY")
      set_target_properties(${TARGET} PROPERTIES
        PDB_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/symbols")
      target_link_options(${TARGET} PRIVATE
        "$<$<CONFIG:Release>:/DEBUG:FULL;/OPT:REF;/OPT:ICF;/INCREMENTAL:NO>")
    endif()
  endif()
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

# Link to the import libraries from the same FFmpegKit bundle as the runner.
get_target_property(FFMPEG_PLUGIN_BUILD ffmpeg_kit_flutter_new_plugin BINARY_DIR)
set(FFMPEG_ENCODER_SDK "${FFMPEG_PLUGIN_BUILD}/ffmpeg-kit")
add_library(reveric_video SHARED "../lib/shared/services/compose/video_encoder.c")
target_link_libraries(${BINARY_NAME} PRIVATE reveric_video)
if(MSVC)
  target_compile_options(${BINARY_NAME} PRIVATE /utf-8)
  target_compile_options(reveric_video PRIVATE /utf-8)
endif()
set_target_properties(reveric_video PROPERTIES PREFIX "" C_STANDARD 11 C_STANDARD_REQUIRED ON)
target_include_directories(reveric_video PRIVATE "${FFMPEG_ENCODER_SDK}/include")
foreach(lib avformat avcodec avutil swscale)
  target_link_libraries(reveric_video PRIVATE "${FFMPEG_ENCODER_SDK}/bin/${lib}.lib")
endforeach()
list(APPEND PLUGIN_BUNDLED_LIBRARIES "$<TARGET_FILE:reveric_video>")


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

set(DEPTH_RUNTIME_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../build/depth-native/product-windows")
set(DEPTH_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../third/depth-native")
find_program(DEPTH_POWERSHELL NAMES pwsh.exe powershell.exe)
if(NOT DEPTH_POWERSHELL)
  message(FATAL_ERROR "PowerShell is required to prepare the Depth runtime")
endif()
execute_process(
  COMMAND "${DEPTH_POWERSHELL}" -NoProfile -ExecutionPolicy Bypass -File
          "${DEPTH_SOURCE_DIR}/prepare-product-windows.ps1"
  RESULT_VARIABLE DEPTH_RESULT)
if(NOT "${DEPTH_RESULT}" STREQUAL "0")
  message(FATAL_ERROR "Depth runtime preparation failed: ${DEPTH_RESULT}")
endif()
install(CODE "file(REMOVE \"\${CMAKE_INSTALL_PREFIX}/depth/bin/depth-native.exe\")"
  COMPONENT Runtime)
install(DIRECTORY "${DEPTH_RUNTIME_DIR}/" DESTINATION "${CMAKE_INSTALL_PREFIX}/depth"
  COMPONENT Runtime)

# Ship the same compiler as the Flutter engine used by this build.
get_directory_property(COMPOSE_SDK DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_ROOT)
get_directory_property(COMPOSE_PLATFORM DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_TARGET_PLATFORM)
install(PROGRAMS "${COMPOSE_SDK}/bin/cache/artifacts/engine/${COMPOSE_PLATFORM}/impellerc.exe"
  DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)

set(BOB_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/director/embed_bob.py")
set(BOB_LICENSE "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/director/bob.LICENSE")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${BOB_SCRIPT}" "${BOB_LICENSE}")
execute_process(
  COMMAND python "${BOB_SCRIPT}" windows-x86_64.exe "${CMAKE_BINARY_DIR}/bob"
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

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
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
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
