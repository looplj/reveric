cmake_minimum_required(VERSION 3.22)
project(reveric_video LANGUAGES C)

# The FFmpegKit AAR ships shared objects without C headers. Only use the
# matching upstream public headers, never compile a second FFmpeg runtime.
include(FetchContent)
FetchContent_Declare(ffmpeg_headers
  URL https://ffmpeg.org/releases/ffmpeg-8.1.2.tar.xz
  URL_HASH SHA256=464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c)
FetchContent_MakeAvailable(ffmpeg_headers)

# FFmpeg configure generates this public header for little-endian Android.
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/libavutil/avconfig.h"
  "#pragma once\n#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n")
add_library(reveric_video SHARED "../../lib/shared/services/compose/video_encoder.c")
target_include_directories(reveric_video PRIVATE
  "${CMAKE_CURRENT_BINARY_DIR}" "${ffmpeg_headers_SOURCE_DIR}")
foreach(lib avformat avcodec avutil swscale)
  target_link_libraries(reveric_video PRIVATE "${FFMPEG_KIT_LIBS}/${ANDROID_ABI}/lib${lib}.so")
endforeach()
