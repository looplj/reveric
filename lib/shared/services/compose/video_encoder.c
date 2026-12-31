// 职责: 为单次合成导出保持一个 H.264 / HEVC 编码会话，将合成帧或原生像素缓冲写成无声 MP4。
// 关联文件:
//   lib/shared/services/compose/video_encoder.dart
//   lib/shared/services/compose/VideoTextures.swift
//   lib/shared/services/production/runtime.dart

// FFmpeg 头文件含有 Clang 无法解析的 Doxygen 标签。
#ifdef __clang__
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdocumentation"
#endif
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#ifdef __APPLE__
#include <libavutil/hwcontext_videotoolbox.h>
extern int32_t reveric_apple_take_pixel(int64_t token, void **out);
#endif
#ifdef _WIN32
#include <windows.h>
#include "windows_encoder.h"
#endif
#include <libswscale/swscale.h>
#ifdef __clang__
#pragma clang diagnostic pop
#endif

#include <stdlib.h>
#include <string.h>

#if LIBAVCODEC_VERSION_MAJOR != 62 || LIBAVFORMAT_VERSION_MAJOR != 62 || \
    LIBAVUTIL_VERSION_MAJOR != 60 || LIBSWSCALE_VERSION_MAJOR != 9
#error "Expected FFmpeg 8.x headers matching the bundled FFmpegKit libraries"
#endif

// 入口由 Dart FFI 动态查找，链接器无法从本地调用图判断其存活。
#ifdef _WIN32
#define VIDEO_API __declspec(dllexport)
#else
#define VIDEO_API __attribute__((visibility("default"), used))
#endif

#define CHECK(call)                           \
  do {                                        \
    int result = (call);                      \
    if (result < 0) {                         \
      return result;                          \
    }                                         \
  } while (0)

// 与 Dart 的候选顺序独立，值是进程内 ABI。硬件能力以实际分辨率建会话为准。
enum { SOFTWARE, VT, NVENC, VAAPI, MF, MEDIACODEC };
#ifdef __linux__
// Android 与 Linux 共用 I420 平面接口；Linux 的 FFmpegKit 禁用了 NVENC / VAAPI。
#ifdef __ANDROID__
int reveric_hw_open(void **, const char *, int, int, int, int, int);
#else
int reveric_linux_open(void **, const char *, int, int, int, int, int, int);
#endif
int reveric_hw_push(void *, const uint8_t *, const uint8_t *, const uint8_t *, int);
int reveric_hw_finish(void *);
void reveric_hw_dispose(void *);
#endif

typedef struct {
  AVFormatContext *format;
  AVCodecContext *codec;
  AVStream *stream;
  struct SwsContext *scale;
  AVFrame *frame;
  AVPacket *packet;
  int64_t next_pts;
  int64_t convert_us;
  void *hardware;
  AVFrame *input;
#ifdef _WIN32
  AVBSFContext *metadata;
#endif
} VideoEncoder;

VIDEO_API int reveric_video_error(int code, char *buffer, int size) {
  if (!buffer || size <= 0) {
    return AVERROR(EINVAL);
  }
  return av_strerror(code, buffer, (size_t)size);
}

// 也用于部分初始化失败和取消。只有 finish 才排空编码器并提交文件尾。
VIDEO_API void reveric_video_dispose(VideoEncoder *video) {
  if (!video) {
    return;
  }
#ifdef __linux__
  if (video->hardware) reveric_hw_dispose(video->hardware);
#endif
#ifdef _WIN32
  av_bsf_free(&video->metadata);
#endif
  av_frame_free(&video->input);
  av_packet_free(&video->packet);
  av_frame_free(&video->frame);
  sws_freeContext(video->scale);
  avcodec_free_context(&video->codec);
  if (video->format) {
    avio_closep(&video->format->pb);
    avformat_free_context(video->format);
  }
  free(video);
}

static int setup_pixels(VideoEncoder *video, int width, int height,
                        enum AVPixelFormat format) {
  video->scale = sws_getContext(width, height, AV_PIX_FMT_RGBA, width, height,
                                format, SWS_BICUBIC, NULL, NULL, NULL);
  if (!video->scale) {
    return AVERROR(ENOMEM);
  }
  // 全范围 RGBA 转为有限范围 YUV，确保实际像素和流中的 BT.709 标记一致。
  const int *matrix = sws_getCoefficients(SWS_CS_ITU709);
  CHECK(sws_setColorspaceDetails(video->scale, matrix, 1, matrix, 0, 0,
                                 1 << 16, 1 << 16));
  AVFrame *frame = video->frame = av_frame_alloc();
  video->input = av_frame_alloc();
  if (!frame || !video->input) return AVERROR(ENOMEM);
  frame->width = width;
  frame->height = height;
  frame->format = format;
  frame->colorspace = AVCOL_SPC_BT709;
  frame->color_primaries = AVCOL_PRI_BT709;
  frame->color_trc = AVCOL_TRC_BT709;
  frame->color_range = AVCOL_RANGE_MPEG;
#ifdef __APPLE__
  if (video->codec->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX) {
    // 合成帧按需映射为可写 NV12 平面，直出帧无需分配像素存储。
    return 0;
  }
#endif
  CHECK(av_frame_get_buffer(frame, video->hardware ? 1 : 32));

  return 0;
}

static int setup_video(VideoEncoder *video, const char *path, int width,
                       int height, int fps, int crf, int hevc, int bitrate, int mode) {
#ifdef __ANDROID__
  if (mode == MEDIACODEC) {
    CHECK(reveric_hw_open(&video->hardware, path, width, height, fps, bitrate, hevc));
    return setup_pixels(video, width, height, AV_PIX_FMT_YUV420P);
  }
#elif defined(__linux__)
  if (mode == NVENC || mode == VAAPI) {
    CHECK(reveric_linux_open(&video->hardware, path, width, height, fps, bitrate, hevc, mode));
    return setup_pixels(video, width, height, AV_PIX_FMT_YUV420P);
  }
#endif
  static const char *const names[][2] = {
    [SOFTWARE] = {"libx264", "libx265"},
    [VT] = {"h264_videotoolbox", "hevc_videotoolbox"},
    [MF] = {"h264_mf", "hevc_mf"},
  };
  if (mode < SOFTWARE || mode > MF || !names[mode][hevc]) return AVERROR(EINVAL);
  const AVCodec *encoder = avcodec_find_encoder_by_name(names[mode][hevc]);
  if (!encoder) {
    return AVERROR_ENCODER_NOT_FOUND;
  }
  CHECK(avformat_alloc_output_context2(&video->format, NULL, "mp4", path));
  video->codec = avcodec_alloc_context3(encoder);
  video->stream = avformat_new_stream(video->format, NULL);
  video->packet = av_packet_alloc();
  if (!video->codec || !video->stream || !video->packet) {
    return AVERROR(ENOMEM);
  }

  AVCodecContext *codec = video->codec;
  codec->width = width;
  codec->height = height;
  codec->time_base = av_make_q(1, fps);
  codec->framerate = av_make_q(fps, 1);
  codec->pix_fmt = mode == MF ? AV_PIX_FMT_NV12 : AV_PIX_FMT_YUV420P;
  if (hevc) codec->codec_tag = MKTAG('h','v','c','1');
  codec->colorspace = AVCOL_SPC_BT709;
  codec->color_primaries = AVCOL_PRI_BT709;
  codec->color_trc = AVCOL_TRC_BT709;
  codec->color_range = AVCOL_RANGE_MPEG;
  codec->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  // 低分辨率输出按像素吞吐量控制码率，避免固定质量硬编放大噪声和文件体积。
  codec->gop_size = fps * 3;
  codec->max_b_frames = 0;
  if (mode != SOFTWARE) codec->bit_rate = bitrate;
  if (mode == VT) {
#ifdef __APPLE__
    codec->pix_fmt = AV_PIX_FMT_VIDEOTOOLBOX;
    codec->sw_pix_fmt = AV_PIX_FMT_NV12;
    CHECK(av_hwdevice_ctx_create(&codec->hw_device_ctx, AV_HWDEVICE_TYPE_VIDEOTOOLBOX,
                                 NULL, NULL, 0));
    codec->hw_frames_ctx = av_hwframe_ctx_alloc(codec->hw_device_ctx);
    if (!codec->hw_frames_ctx) return AVERROR(ENOMEM);
    AVHWFramesContext *pool = (AVHWFramesContext *)codec->hw_frames_ctx->data;
    pool->format = codec->pix_fmt;
    pool->sw_format = codec->sw_pix_fmt;
    pool->width = width;
    pool->height = height;
    ((AVVTFramesContext *)pool->hwctx)->color_range = codec->color_range;
    CHECK(av_hwframe_ctx_init(codec->hw_frames_ctx));
#endif
    CHECK(av_opt_set_int(codec->priv_data, "allow_sw", 0, 0));
    CHECK(av_opt_set_int(codec->priv_data, "realtime", 0, 0));
#ifdef _WIN32
  } else if (mode == MF) {
    CHECK(configure_mf(codec, bitrate));
#endif
  } else if (mode == SOFTWARE) {
    CHECK(av_opt_set(codec->priv_data, "preset", "veryfast", 0));
    CHECK(av_opt_set_double(codec->priv_data, "crf", crf, 0));
  }
  // 打开编码器失败可以换编码器重试，后续 IO 和送帧错误必须原样传播。
  int status = avcodec_open2(codec, encoder, NULL);
  if (status < 0) {
    av_log(codec, AV_LOG_ERROR, "Cannot open %s (%d)\n", encoder->name, status);
    return status == AVERROR(ENOMEM) ? status : AVERROR_ENCODER_NOT_FOUND;
  }
  CHECK(avcodec_parameters_from_context(video->stream->codecpar, codec));
  video->stream->time_base = av_make_q(1, fps * 1000);
  video->stream->avg_frame_rate = codec->framerate;
#ifdef _WIN32
  if (mode == MF && hevc) {
    CHECK(configure_mf_metadata(&video->metadata, video->stream));
  }
#endif

  CHECK(setup_pixels(video, width, height,
                     mode == VT ? codec->sw_pix_fmt : codec->pix_fmt));
  CHECK(avio_open(&video->format->pb, path, AVIO_FLAG_WRITE));
  CHECK(avformat_write_header(video->format, NULL));
  return video->format->pb->error;
}

VIDEO_API int reveric_video_open(VideoEncoder **out, const char *path, int width,
                                 int height, int fps, int crf, int hevc,
                                 int bitrate, int mode) {
  if (!out) {
    return AVERROR(EINVAL);
  }
  *out = NULL;
  // 仅接收导出目录下的绝对路径，避免 libav 将字符串解释为协议地址。
  if (!path || !*path || width < 2 || height < 2 ||
      (width > 3840 && (width > 5040 || height > 2160)) ||
      height > 3840 || (width & 1) || (height & 1) || fps < 1 || fps > 60) {
    return AVERROR(EINVAL);
  }
#ifdef _WIN32
  int drive = (path[0] >= 'A' && path[0] <= 'Z') ||
              (path[0] >= 'a' && path[0] <= 'z');
  if (!(drive && path[1] == ':' && (path[2] == '\\' || path[2] == '/')) &&
      !(path[0] == '\\' && path[1] == '\\')) {
    return AVERROR(EINVAL);
  }
#else
  if (path[0] != '/') {
    return AVERROR(EINVAL);
  }
#endif
  if (crf < 0 || crf > 51 || bitrate <= 0 || (hevc != 0 && hevc != 1)) {
    return AVERROR(EINVAL);
  }
  VideoEncoder *video = calloc(1, sizeof(*video));
  if (!video) {
    return AVERROR(ENOMEM);
  }
  int status = setup_video(video, path, width, height, fps, crf, hevc,
                           bitrate, mode);
  if (status < 0) {
    reveric_video_dispose(video);
    return status;
  }
  *out = video;
  return 0;
}

// 每次送帧后读尽可用包。送入 NULL 后必须一直读到 EOF，避免漏掉延迟帧。
static int encode_frame(VideoEncoder *video, AVFrame *frame) {
  CHECK(avcodec_send_frame(video->codec, frame));
  for (;;) {
    AVPacket *packet = video->packet;
    int status = avcodec_receive_packet(video->codec, packet);
    if (status < 0) {
      int expected = frame ? AVERROR(EAGAIN) : AVERROR_EOF;
      return status == expected ? 0 : status;
    }
    packet->stream_index = video->stream->index;
    packet->duration = 1;
    av_packet_rescale_ts(packet, video->codec->time_base, video->stream->time_base);
#ifdef _WIN32
    if (video->metadata) {
      // hevc_metadata 逐包原位修改已编码的参数集，不缓冲或重排帧。
      CHECK(av_bsf_send_packet(video->metadata, packet));
      CHECK(av_bsf_receive_packet(video->metadata, packet));
    }
#endif
    CHECK(av_interleaved_write_frame(video->format, packet));
    CHECK(video->format->pb->error);
  }
}

static int push_frames(VideoEncoder *video, AVFrame *frame, int repetitions) {
#ifdef __linux__
  if (video->hardware) return reveric_hw_push(video->hardware, frame->data[0], frame->data[1], frame->data[2], repetitions);
#endif
  // 重复画面只转换一次，逐帧写入独立时间戳，维持恒定帧率。
  for (int i = 0; i < repetitions; ++i) {
    frame->pts = video->next_pts++;
    frame->duration = 1;
    CHECK(encode_frame(video, frame));
  }
  return 0;
}

// 两个槽由发送端持有。编码器可能异步保留输入引用，复用前检查可写性，
// 避免 Dart -> FFI 后再逐行复制一遍 I420，也不覆盖编码器仍持有的帧。
VIDEO_API uint8_t *reveric_video_buffer(AVBufferRef **slot, int size) {
  if (!slot || size <= 0) return NULL;
  if (*slot && (!av_buffer_is_writable(*slot) || (*slot)->size < (size_t)size + AV_INPUT_BUFFER_PADDING_SIZE)) {
    av_buffer_unref(slot);
  }
  if (!*slot) *slot = av_buffer_allocz((size_t)size + AV_INPUT_BUFFER_PADDING_SIZE);
  return *slot ? (*slot)->data : NULL;
}

VIDEO_API void reveric_video_release(AVBufferRef **slot) {
  av_buffer_unref(slot);
}

VIDEO_API int64_t reveric_video_conversion_us(VideoEncoder *video) {
  return video->convert_us;
}

#ifdef __APPLE__
static void release_pixel(void *opaque, uint8_t *data) {
  (void)opaque;
  CVPixelBufferRelease((CVPixelBufferRef)data);
}

// 消费 Swift 转移的 +1 引用。FFmpeg 用 data[3] 取像素，异步编码期间
// 会保留 buf[0]，最后一个引用释放时再交回 CoreVideo，整个过程不映射像素。
VIDEO_API int reveric_video_push_pixel(VideoEncoder *video, int64_t token,
                                       int repetitions) {
  void *out = NULL;
  int32_t result = reveric_apple_take_pixel(token, &out);
  if (result != 0) return result == -2 ? AVERROR_EXTERNAL : AVERROR(EINVAL);
  CVPixelBufferRef pixel = out;
  if (!video || video->codec->pix_fmt != AV_PIX_FMT_VIDEOTOOLBOX ||
      repetitions < 1 || repetitions > 3600 ||
      CVPixelBufferGetPixelFormatType(pixel) != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
      CVPixelBufferGetWidth(pixel) != (size_t)video->codec->width ||
      CVPixelBufferGetHeight(pixel) != (size_t)video->codec->height) {
    CVPixelBufferRelease(pixel);
    return AVERROR(EINVAL);
  }
  AVFrame *input = video->input;
  input->buf[0] = av_buffer_create((uint8_t *)pixel, sizeof(pixel),
                                  release_pixel, NULL, AV_BUFFER_FLAG_READONLY);
  if (!input->buf[0]) {
    CVPixelBufferRelease(pixel);
    return AVERROR(ENOMEM);
  }
  input->format = AV_PIX_FMT_VIDEOTOOLBOX;
  input->width = video->codec->width;
  input->height = video->codec->height;
  input->data[3] = (uint8_t *)pixel;
  int status = av_frame_copy_props(input, video->frame);
  if (status >= 0) status = push_frames(video, input, repetitions);
  av_frame_unref(input);
  return status;
}
#endif

// RGBA 经 swscale 转色；已有 I420 的 Y 平面只需按步长复制，并交错 UV。
static int fill_frame(VideoEncoder *video, AVFrame *dst, const uint8_t *bytes,
                      int rgba) {
  const int width = dst->width, height = dst->height;
  if (rgba) {
    const uint8_t *planes[4] = {bytes};
    int strides[4] = {width * 4};
    int lines = sws_scale(video->scale, planes, strides, 0, height,
                          dst->data, dst->linesize);
    if (lines != height) return lines < 0 ? lines : AVERROR(EIO);
    return 0;
  }
  for (int y = 0; y < height; y++) {
    memcpy(dst->data[0] + y * dst->linesize[0], bytes + y * width, width);
  }
  const uint8_t *u = bytes + width * height, *v = u + width * height / 4;
  for (int y = 0; y < height / 2; y++) {
    uint8_t *uv = dst->data[1] + y * dst->linesize[1];
    for (int x = 0; x < width; x += 2) {
      uv[x] = *u++;
      uv[x + 1] = *v++;
    }
  }
  return 0;
}

static int convert_and_push(VideoEncoder *video, const uint8_t *bytes,
                            int repetitions, int rgba) {
  int64_t start = av_gettime_relative();
#ifdef __APPLE__
  if (video->codec->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX) {
    AVFrame *input = video->input;
    AVFrame *map = av_frame_alloc();
    if (!map) return AVERROR(ENOMEM);
    int status = av_hwframe_get_buffer(video->codec->hw_frames_ctx, input, 0);
    if (status >= 0) status = av_frame_copy_props(input, video->frame);
    if (status >= 0) {
      status = av_hwframe_map(map, input, AV_HWFRAME_MAP_WRITE | AV_HWFRAME_MAP_OVERWRITE);
    }
    if (status >= 0) status = fill_frame(video, map, bytes, rgba);
    // 释放映射，解锁 CVPixelBuffer 后才能让 VideoToolbox 异步读取。
    av_frame_free(&map);
    if (status >= 0) {
      status = av_vt_pixbuf_set_attachments(video->codec, (CVPixelBufferRef)input->data[3], input);
    }
    video->convert_us += av_gettime_relative() - start;
    if (status >= 0) status = push_frames(video, input, repetitions);
    av_frame_unref(input);
    return status;
  }
#endif
  AVFrame *frame = video->frame;
  CHECK(av_frame_make_writable(frame));
  CHECK(fill_frame(video, frame, bytes, rgba));
  video->convert_us += av_gettime_relative() - start;
  return push_frames(video, frame, repetitions);
}

VIDEO_API int reveric_video_push(VideoEncoder *video, AVBufferRef **slot,
                                 int repetitions) {
  if (!video || !slot || !*slot || repetitions < 1 || repetitions > 3600)
    return AVERROR(EINVAL);
  if ((*slot)->size < (size_t)video->frame->width * video->frame->height * 4 +
                      AV_INPUT_BUFFER_PADDING_SIZE) return AVERROR(EINVAL);
  return convert_and_push(video, (*slot)->data, repetitions, 1);
}

// 直接引用发送端的 AVBufferRef，异步编码器仍持有帧时发送端会换用新缓冲区。
static int push_packed(VideoEncoder *video, AVBufferRef **slot, int repetitions) {
  AVFrame *frame = video->frame;
  const int width = frame->width, height = frame->height;
  const int area = width * height;
  uint8_t *bytes = (*slot)->data;
  AVFrame *input = video->input;
  av_frame_unref(input);
  input->format = frame->format;
  input->width = width;
  input->height = height;
  CHECK(av_frame_copy_props(input, frame));
  input->buf[0] = av_buffer_ref(*slot);
  if (!input->buf[0]) return AVERROR(ENOMEM);
  input->data[0] = bytes;
  input->data[1] = bytes + area;
  input->linesize[0] = width;
  if (frame->format == AV_PIX_FMT_NV12) {
    input->linesize[1] = width;
  } else {
    input->data[2] = bytes + area + area / 4;
    input->linesize[1] = input->linesize[2] = width / 2;
  }
  int status = push_frames(video, input, repetitions);
  av_frame_unref(input);
  return status;
}

#ifdef _WIN32
// MethodChannel 只传一次性编号，不接收地址。解码线程写入期间独立持有
// AVBufferRef，即使编码器因取消或错误提前销毁，也不会释放仍在写的像素。
typedef struct NV12Lease {
  struct NV12Lease *next;
  int64_t token;
  int width, height;
  AVBufferRef *buffer;
  enum { NV12_RESERVED, NV12_WRITING, NV12_WRITTEN, NV12_ABANDONED } state;
} NV12Lease;

static SRWLOCK lease_lock = SRWLOCK_INIT;
static NV12Lease *leases;
static int64_t next_token;

// 仅在持锁时操作链表，驱动调用、等待和像素复制均在锁外执行。
static NV12Lease **find_lease(int64_t token) {
  NV12Lease **link = &leases;
  while (*link && (*link)->token != token) link = &(*link)->next;
  return link;
}

static void drop_lease(NV12Lease **link) {
  NV12Lease *lease = *link;
  *link = lease->next;
  av_buffer_unref(&lease->buffer);
  free(lease);
}

VIDEO_API int64_t reveric_video_reserve_nv12(AVBufferRef **slot, int width,
                                             int height) {
  if (width <= 0 || height <= 0 || ((width | height) & 1) ||
      (int64_t)width * height > INT_MAX / 3 ||
      !reveric_video_buffer(slot, width * height * 3 / 2)) return 0;
  NV12Lease *lease = calloc(1, sizeof(*lease));
  if (!lease) return 0;
  lease->buffer = av_buffer_ref(*slot);
  if (!lease->buffer) {
    free(lease);
    return 0;
  }
  lease->width = width;
  lease->height = height;
  AcquireSRWLockExclusive(&lease_lock);
  next_token = next_token == INT64_MAX ? 1 : next_token + 1;
  lease->token = next_token;
  lease->next = leases;
  leases = lease;
  ReleaseSRWLockExclusive(&lease_lock);
  return lease->token;
}

VIDEO_API int reveric_video_acquire_nv12(int64_t token, int width, int height,
                                         uint8_t **data) {
  int result = -1;
  AcquireSRWLockExclusive(&lease_lock);
  NV12Lease *lease = *find_lease(token);
  if (data && lease && lease->state == NV12_RESERVED &&
      lease->width == width && lease->height == height) {
    lease->state = NV12_WRITING;
    *data = lease->buffer->data;
    result = 0;
  }
  ReleaseSRWLockExclusive(&lease_lock);
  return result;
}

VIDEO_API void reveric_video_release_nv12(int64_t token) {
  AcquireSRWLockExclusive(&lease_lock);
  NV12Lease **link = find_lease(token);
  if (*link && (*link)->state == NV12_ABANDONED) {
    drop_lease(link);
  } else if (*link && (*link)->state == NV12_WRITING) {
    (*link)->state = NV12_WRITTEN;
  }
  ReleaseSRWLockExclusive(&lease_lock);
}

VIDEO_API int reveric_video_end_nv12(int64_t token) {
  AcquireSRWLockExclusive(&lease_lock);
  NV12Lease **link = find_lease(token);
  int written = *link && (*link)->state == NV12_WRITTEN;
  if (*link && (*link)->state == NV12_WRITING) {
    (*link)->state = NV12_ABANDONED;
  } else if (*link && (*link)->state != NV12_ABANDONED) {
    drop_lease(link);
  }
  ReleaseSRWLockExclusive(&lease_lock);
  return written;
}

VIDEO_API int reveric_video_push_nv12(VideoEncoder *video, AVBufferRef **slot,
                                      int repetitions) {
  if (!video || !slot || !*slot || repetitions < 1 || repetitions > 3600 ||
      video->frame->format != AV_PIX_FMT_NV12 ||
      (*slot)->size < (size_t)video->frame->width * video->frame->height * 3 / 2 +
                          AV_INPUT_BUFFER_PADDING_SIZE) {
    return AVERROR(EINVAL);
  }
  return push_packed(video, slot, repetitions);
}
#endif

VIDEO_API int reveric_video_push_i420(VideoEncoder *video, AVBufferRef **slot,
                                      int repetitions) {
  if (!video || !slot || !*slot || repetitions < 1 || repetitions > 3600)
    return AVERROR(EINVAL);
  AVFrame *frame = video->frame;
  int width = frame->width, height = frame->height;
  int area = width * height;
  if ((*slot)->size < (size_t)area * 3 / 2 + AV_INPUT_BUFFER_PADDING_SIZE)
    return AVERROR(EINVAL);
  uint8_t *bytes = (*slot)->data;
#ifdef __linux__
  if (video->hardware) return reveric_hw_push(video->hardware, bytes, bytes + area, bytes + area + area / 4, repetitions);
#endif
  if (frame->format == AV_PIX_FMT_YUV420P) {
    return push_packed(video, slot, repetitions);
  }
  return convert_and_push(video, bytes, repetitions, 0);
}

VIDEO_API int reveric_video_finish(VideoEncoder *video) {
#ifdef __linux__
  if (video && video->hardware) return reveric_hw_finish(video->hardware);
#endif
  if (!video || !video->format->pb || !video->next_pts) {
    return AVERROR(EINVAL);
  }
  CHECK(encode_frame(video, NULL));
  CHECK(av_write_trailer(video->format));
  CHECK(video->format->pb->error);
  return avio_closep(&video->format->pb);
}
