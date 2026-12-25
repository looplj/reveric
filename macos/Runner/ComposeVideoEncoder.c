// 职责: 为单次合成导出保持一个 VideoToolbox 编码会话，将 RGBA 帧写成无声 MP4。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/production/runtime.dart

// FFmpeg 头文件含有 Clang 无法解析的 Doxygen 标签。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdocumentation"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
#pragma clang diagnostic pop

#include <stdlib.h>

// 入口仅由 Dart FFI 通过进程符号表调用，链接器无法从本地调用图判断其存活。
#define VIDEO_API __attribute__((visibility("default"), used))
#define CHECK(call)                           \
  do {                                        \
    int result = (call);                      \
    if (result < 0) {                         \
      return result;                          \
    }                                         \
  } while (0)

typedef struct {
  AVFormatContext *format;
  AVCodecContext *codec;
  AVStream *stream;
  struct SwsContext *scale;
  AVFrame *frame;
  AVPacket *packet;
  int64_t next_pts;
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

static int setup_video(VideoEncoder *video, const char *path, int width,
                       int height, int fps, int quality) {
  const AVCodec *encoder = avcodec_find_encoder_by_name("h264_videotoolbox");
  if (!encoder) {
    return AVERROR_ENCODER_NOT_FOUND;
  }
  CHECK(avformat_alloc_output_context2(&video->format, NULL, "mp4", path));
  video->codec = avcodec_alloc_context3(encoder);
  video->stream = avformat_new_stream(video->format, NULL);
  video->frame = av_frame_alloc();
  video->packet = av_packet_alloc();
  if (!video->codec || !video->stream || !video->frame || !video->packet) {
    return AVERROR(ENOMEM);
  }

  AVCodecContext *codec = video->codec;
  codec->width = width;
  codec->height = height;
  codec->time_base = (AVRational){1, fps};
  codec->framerate = (AVRational){fps, 1};
  codec->pix_fmt = AV_PIX_FMT_YUV420P;
  codec->colorspace = AVCOL_SPC_BT709;
  codec->color_primaries = AVCOL_PRI_BT709;
  codec->color_trc = AVCOL_TRC_BT709;
  codec->color_range = AVCOL_RANGE_MPEG;
  codec->flags |= AV_CODEC_FLAG_GLOBAL_HEADER | AV_CODEC_FLAG_QSCALE;
  codec->global_quality = quality * FF_QP2LAMBDA;
  codec->max_b_frames = 0;
  codec->gop_size = fps;
  CHECK(av_opt_set_int(codec->priv_data, "allow_sw", 1, 0));
  CHECK(av_opt_set_int(codec->priv_data, "realtime", 0, 0));
  // 只有编码器不可用时，调用方才可在尚未写帧前改走分块编码。
  int status = avcodec_open2(codec, encoder, NULL);
  if (status < 0) {
    av_log(codec, AV_LOG_ERROR, "Cannot open h264_videotoolbox: %s (%d)\n",
           av_err2str(status), status);
    return AVERROR_ENCODER_NOT_FOUND;
  }
  CHECK(avcodec_parameters_from_context(video->stream->codecpar, codec));
  video->stream->time_base = (AVRational){1, fps * 1000};
  video->stream->avg_frame_rate = codec->framerate;

  video->scale = sws_getContext(width, height, AV_PIX_FMT_RGBA, width, height,
                                codec->pix_fmt, SWS_BICUBIC, NULL, NULL, NULL);
  if (!video->scale) {
    return AVERROR(ENOMEM);
  }
  // 全范围 RGBA 转为有限范围 YUV，确保实际像素和流中的 BT.709 标记一致。
  const int *matrix = sws_getCoefficients(SWS_CS_ITU709);
  CHECK(sws_setColorspaceDetails(video->scale, matrix, 1, matrix, 0, 0,
                                 1 << 16, 1 << 16));
  AVFrame *frame = video->frame;
  frame->width = width;
  frame->height = height;
  frame->format = codec->pix_fmt;
  frame->colorspace = codec->colorspace;
  frame->color_primaries = codec->color_primaries;
  frame->color_trc = codec->color_trc;
  frame->color_range = codec->color_range;
  CHECK(av_frame_get_buffer(frame, 32));

  CHECK(avio_open(&video->format->pb, path, AVIO_FLAG_WRITE));
  CHECK(avformat_write_header(video->format, NULL));
  return video->format->pb->error;
}

VIDEO_API int reveric_video_open(VideoEncoder **out, const char *path, int width,
                                 int height, int fps, int quality) {
  if (!out) {
    return AVERROR(EINVAL);
  }
  *out = NULL;
  // 仅接收导出目录下的绝对路径，避免 libav 将字符串解释为协议地址。
  if (!path || path[0] != '/' || width < 2 || height < 2 || width > 3840 ||
      height > 3840 || (width & 1) || (height & 1) || fps < 1 || fps > 60 ||
      quality < 45 || quality > 88) {
    return AVERROR(EINVAL);
  }
  VideoEncoder *video = calloc(1, sizeof(*video));
  if (!video) {
    return AVERROR(ENOMEM);
  }
  int status = setup_video(video, path, width, height, fps, quality);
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
    CHECK(av_interleaved_write_frame(video->format, packet));
    CHECK(video->format->pb->error);
  }
}

// 调用方保证输入为 width * height * 4 字节连续 RGBA，末尾保留 SIMD 填充。
// sws_scale 同步消费输入，返回后立即可复用缓冲区。
VIDEO_API int reveric_video_push(VideoEncoder *video, const uint8_t *rgba,
                                 int repetitions) {
  if (!video || !video->format->pb || !rgba || repetitions < 1 ||
      repetitions > 3600) {
    return AVERROR(EINVAL);
  }
  AVFrame *frame = video->frame;
  CHECK(av_frame_make_writable(frame));
  const uint8_t *planes[4] = {rgba};
  int strides[4] = {frame->width * 4};
  int lines = sws_scale(video->scale, planes, strides, 0, frame->height,
                        frame->data, frame->linesize);
  if (lines != frame->height) {
    return lines < 0 ? lines : AVERROR(EIO);
  }
  // 重复画面只转换一次，逐帧写入独立时间戳，维持恒定帧率。
  for (int i = 0; i < repetitions; ++i) {
    frame->pts = video->next_pts++;
    frame->duration = 1;
    CHECK(encode_frame(video, frame));
  }
  return 0;
}

VIDEO_API int reveric_video_finish(VideoEncoder *video) {
  if (!video || !video->format->pb || !video->next_pts) {
    return AVERROR(EINVAL);
  }
  CHECK(encode_frame(video, NULL));
  CHECK(av_write_trailer(video->format));
  CHECK(video->format->pb->error);
  return avio_closep(&video->format->pb);
}
