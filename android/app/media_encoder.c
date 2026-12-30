// Compose owns drawing on Flutter GPU. Keep the platform-specific codec here:
// accept I420 planes across FFI, feed a hardware MediaCodec and use
// libavformat for the same exact frame timebase as other Compose MP4 chunks.
#include <android/api-level.h>
#include <jni.h>
#include <media/NdkMediaCodec.h>
#include <libavcodec/avcodec.h>
#include <libavcodec/jni.h>
#include <libavformat/avformat.h>
#include <libavutil/time.h>
#include <string.h>

enum { I420 = 19, NV12 = 21 }; // MediaCodecInfo.CodecCapabilities COLOR_Format*
typedef struct {
  AMediaCodec *codec;
  AVFormatContext *mux;
  AVStream *video;
  AVPacket *packet;
  int fps, width, height, stride, rows, layout;
  int started, header, eos;
  int64_t sent, received;
} Encoder;

// MediaCodecInfo.isHardwareAccelerated is available on API 29. The equivalent
// NDK codec list needs API 36. Query the framework once per open via FFmpegKit's
// registered VM. No codec branding heuristics and no per-frame JNI callbacks.
static int select_codec(JNIEnv *env, Encoder *s, const char *type, int bitrate) {
  jclass list = (*env)->FindClass(env, "android/media/MediaCodecList");
  if (!list) return AVERROR_EXTERNAL;
  jclass info = (*env)->FindClass(env, "android/media/MediaCodecInfo");
  if (!info) return AVERROR_EXTERNAL;
  jclass caps = (*env)->FindClass(env, "android/media/MediaCodecInfo$CodecCapabilities");
  if (!caps) return AVERROR_EXTERNAL;
  jclass fmt = (*env)->FindClass(env, "android/media/MediaFormat");
  if (!fmt) return AVERROR_EXTERNAL;
#define METHOD(id, cls, name, sig) \
  jmethodID id = (*env)->GetMethodID(env, cls, name, sig); \
  if (!id) return AVERROR_EXTERNAL
  METHOD(init, list, "<init>", "(I)V");
  METHOD(infos, list, "getCodecInfos", "()[Landroid/media/MediaCodecInfo;");
  METHOD(encoder, info, "isEncoder", "()Z");
  METHOD(hw, info, "isHardwareAccelerated", "()Z");
  METHOD(name, info, "getName", "()Ljava/lang/String;");
  METHOD(types, info, "getSupportedTypes", "()[Ljava/lang/String;");
  METHOD(capabilities, info, "getCapabilitiesForType",
         "(Ljava/lang/String;)Landroid/media/MediaCodecInfo$CodecCapabilities;");
  METHOD(supports, caps, "isFormatSupported", "(Landroid/media/MediaFormat;)Z");
  METHOD(set, fmt, "setInteger", "(Ljava/lang/String;I)V");
#undef METHOD
  jmethodID create = (*env)->GetStaticMethodID(env, fmt, "createVideoFormat",
      "(Ljava/lang/String;II)Landroid/media/MediaFormat;");
  if (!create) return AVERROR_EXTERNAL;
  jobject registry = (*env)->NewObject(env, list, init, 0);
  if (!registry || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
  jobjectArray codecs = (*env)->CallObjectMethod(env, registry, infos);
  if (!codecs || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
  jstring mime = (*env)->NewStringUTF(env, type);
  if (!mime) return AVERROR(ENOMEM);
  jobject format = (*env)->CallStaticObjectMethod(env, fmt, create, mime, s->width, s->height);
  if (!format || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
  const char *keys[] = {"bitrate", "frame-rate", "color-format"};
  const int values[] = {bitrate, s->fps};
  jstring attr[3];
  for (int i = 0; i < 3; ++i) {
    attr[i] = (*env)->NewStringUTF(env, keys[i]);
    if (!attr[i]) return AVERROR(ENOMEM);
    if (i < 2) {
      (*env)->CallVoidMethod(env, format, set, attr[i], values[i]);
      if ((*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
    }
  }
  jfieldID colors = (*env)->GetFieldID(env, caps, "colorFormats", "[I");
  if (!colors) return AVERROR_EXTERNAL;
  jsize count = (*env)->GetArrayLength(env, codecs);
  for (jsize i = 0; i < count; ++i) {
    jobject entry = (*env)->GetObjectArrayElement(env, codecs, i);
    if (!entry) return AVERROR_EXTERNAL;
    jboolean is_encoder = (*env)->CallBooleanMethod(env, entry, encoder);
    if ((*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
    jboolean is_hw = (*env)->CallBooleanMethod(env, entry, hw);
    if ((*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
    if (is_encoder && is_hw) {
      jobjectArray formats = (*env)->CallObjectMethod(env, entry, types);
      if (!formats || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
      jsize n = (*env)->GetArrayLength(env, formats);
      for (jsize j = 0; j < n; ++j) {
        jstring item = (*env)->GetObjectArrayElement(env, formats, j);
        if (!item) return AVERROR_EXTERNAL;
        const char *str = (*env)->GetStringUTFChars(env, item, NULL);
        if (!str) return AVERROR(ENOMEM);
        int match = !strcmp(str, type);
        (*env)->ReleaseStringUTFChars(env, item, str);
        (*env)->DeleteLocalRef(env, item);
        if (!match) continue;
        jobject cap = (*env)->CallObjectMethod(env, entry, capabilities, mime);
        if (!cap || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
        // isFormatSupported alone does not guarantee this byte-buffer layout.
        jintArray array = (*env)->GetObjectField(env, cap, colors);
        if (!array) return AVERROR_EXTERNAL;
        jsize length = (*env)->GetArrayLength(env, array);
        jint *list = (*env)->GetIntArrayElements(env, array, NULL);
        if (!list) return AVERROR(ENOMEM);
        int planar = 0, interleaved = 0;
        for (jsize l = 0; l < length; ++l) {
          planar |= list[l] == I420;
          interleaved |= list[l] == NV12;
        }
        (*env)->ReleaseIntArrayElements(env, array, list, JNI_ABORT);
        (*env)->DeleteLocalRef(env, array);
        const int layouts[] = {I420, NV12};
        for (int k = 0; k < 2; ++k) {
          if (!(k ? interleaved : planar)) continue;
          (*env)->CallVoidMethod(env, format, set, attr[2], layouts[k]);
          if ((*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
          jboolean supported = (*env)->CallBooleanMethod(env, cap, supports, format);
          if ((*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
          if (!supported) continue;
          jstring id = (*env)->CallObjectMethod(env, entry, name);
          if (!id || (*env)->ExceptionCheck(env)) return AVERROR_EXTERNAL;
          const char *codec = (*env)->GetStringUTFChars(env, id, NULL);
          if (!codec) return AVERROR(ENOMEM);
          s->codec = AMediaCodec_createCodecByName(codec);
          (*env)->ReleaseStringUTFChars(env, id, codec);
          s->layout = layouts[k];
          return s->codec ? 0 : AVERROR_EXTERNAL;
        }
        (*env)->DeleteLocalRef(env, cap);
      }
      (*env)->DeleteLocalRef(env, formats);
    }
    (*env)->DeleteLocalRef(env, entry);
  }
  return AVERROR_ENCODER_NOT_FOUND;
}

static int find_hardware(Encoder *s, const char *type, int bitrate) {
  JavaVM *vm = av_jni_get_java_vm(NULL);
  if (!vm) return AVERROR_EXTERNAL;
  JNIEnv *env = NULL;
  int status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
  int attach = status == JNI_EDETACHED;
  if (attach) status = (*vm)->AttachCurrentThread(vm, &env, NULL);
  if (status != JNI_OK) return AVERROR_EXTERNAL;
  int error = AVERROR(ENOMEM);
  if ((*env)->PushLocalFrame(env, 32) == 0) {
    error = select_codec(env, s, type, bitrate);
    (*env)->PopLocalFrame(env, NULL);
  }
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    error = AVERROR_EXTERNAL;
  }
  if (attach) (*vm)->DetachCurrentThread(vm);
  return error;
}

static int configure(Encoder *s, int bitrate, int hevc) {
  const char *mime = hevc ? "video/hevc" : "video/avc";
  int error = find_hardware(s, mime, bitrate);
  if (error < 0) return error;
  AMediaFormat *format = AMediaFormat_new();
  if (!format) return AVERROR(ENOMEM);
  AMediaFormat_setString(format, "mime", mime);
  AMediaFormat_setInt32(format, "width", s->width);
  AMediaFormat_setInt32(format, "height", s->height);
  AMediaFormat_setInt32(format, "color-format", s->layout);
  AMediaFormat_setInt32(format, "frame-rate", s->fps);
  AMediaFormat_setInt32(format, "bitrate", bitrate);
  AMediaFormat_setInt32(format, "max-bframes", 0);
  AMediaFormat_setInt32(format, "i-frame-interval", 3);
  AMediaFormat_setInt32(format, "color-standard", 1);  // BT.709
  AMediaFormat_setInt32(format, "color-transfer", 3);  // SDR
  AMediaFormat_setInt32(format, "color-range", 2);     // limited
  media_status_t result = AMediaCodec_configure(s->codec, format, NULL, NULL,
                                                AMEDIACODEC_CONFIGURE_FLAG_ENCODE);
  AMediaFormat_delete(format);
  if (result == AMEDIA_ERROR_UNSUPPORTED) return AVERROR_ENCODER_NOT_FOUND;
  if (result != AMEDIA_OK) return AVERROR_EXTERNAL;
  if (__builtin_available(android 29, *)) {
    AMediaFormat *actual = AMediaCodec_getInputFormat(s->codec);
    if (!actual) return AVERROR_EXTERNAL;
    AMediaFormat_getInt32(actual, "stride", &s->stride);
    AMediaFormat_getInt32(actual, "slice-height", &s->rows);
    int layout = s->layout;
    AMediaFormat_getInt32(actual, "color-format", &layout);
    // Both the GPU packer and the RGBA conversion produce limited BT.709.
    // Reject a codec that explicitly negotiates a different interpretation.
    int standard = 0, range = 0, transfer = 0;
    AMediaFormat_getInt32(actual, "color-standard", &standard);
    AMediaFormat_getInt32(actual, "color-range", &range);
    AMediaFormat_getInt32(actual, "color-transfer", &transfer);
    AMediaFormat_delete(actual);
    if ((standard && standard != 1) || (range && range != 2) ||
        (transfer && transfer != 3)) return AVERROR_ENCODER_NOT_FOUND;
    if (!s->stride) s->stride = s->width;
    if (!s->rows) s->rows = s->height;
    if (layout != s->layout || s->stride < s->width || s->rows < s->height ||
        s->stride > 16384 || s->rows > 16384 || (s->stride | s->rows) & 1) {
      return AVERROR_ENCODER_NOT_FOUND;
    }
  } else {
    return AVERROR_ENCODER_NOT_FOUND;
  }
  result = AMediaCodec_start(s->codec);
  if (result == AMEDIA_ERROR_UNSUPPORTED) return AVERROR_ENCODER_NOT_FOUND;
  if (result != AMEDIA_OK) return AVERROR_EXTERNAL;
  s->started = 1;
  return 0;
}

void reveric_hw_dispose(void *state) {
  Encoder *s = state;
  if (!s) return;
  if (s->started) AMediaCodec_stop(s->codec);
  if (s->codec) AMediaCodec_delete(s->codec);
  if (s->mux) {
    avio_closep(&s->mux->pb);
    avformat_free_context(s->mux);
  }
  av_packet_free(&s->packet);
  av_free(s);
}

int reveric_hw_open(void **out, const char *path, int width, int height,
                    int fps, int bitrate, int hevc) {
  if (!out || !path || path[0] != '/' || width < 2 || height < 2 ||
      (width | height) & 1 || fps < 1 || bitrate < 1) return AVERROR(EINVAL);
  *out = NULL;
  if (android_get_device_api_level() < 29) return AVERROR_ENCODER_NOT_FOUND;
  Encoder *s = av_mallocz(sizeof(*s));
  if (!s) return AVERROR(ENOMEM);
  s->fps = fps;
  s->width = width;
  s->height = height;
  int error = configure(s, bitrate, hevc);
  if (error < 0) goto fail;
  error = avformat_alloc_output_context2(&s->mux, NULL, "mp4", path);
  if (error < 0) goto fail;
  s->video = avformat_new_stream(s->mux, NULL);
  s->packet = av_packet_alloc();
  if (!s->video || !s->packet) {
    error = AVERROR(ENOMEM);
    goto fail;
  }
  s->video->time_base = av_make_q(1, fps * 1000);
  s->video->avg_frame_rate = av_make_q(fps, 1);
  AVCodecParameters *params = s->video->codecpar;
  params->codec_type = AVMEDIA_TYPE_VIDEO;
  params->codec_id = hevc ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264;
  if (hevc) params->codec_tag = MKTAG('h','v','c','1');
  params->width = width;
  params->height = height;
  params->format = AV_PIX_FMT_YUV420P;
  params->color_primaries = AVCOL_PRI_BT709;
  params->color_trc = AVCOL_TRC_BT709;
  params->color_space = AVCOL_SPC_BT709;
  params->color_range = AVCOL_RANGE_MPEG;
  error = avio_open(&s->mux->pb, path, AVIO_FLAG_WRITE);
  if (error < 0) goto fail;
  *out = s;
  return 0;
fail:
  reveric_hw_dispose(s);
  return error;
}

// AVC supplies separate SPS/PPS, HEVC supplies one VPS/SPS/PPS blob.
// The MP4 muxer consumes the Annex B parameter sets and writes avcC/hvcC.
static int write_header(Encoder *s) {
  if (s->header) return AVERROR_INVALIDDATA;
  AMediaFormat *format = AMediaCodec_getOutputFormat(s->codec);
  if (!format) return AVERROR_EXTERNAL;
  AVCodecParameters *params = s->video->codecpar;
  void *a = NULL, *b = NULL;
  size_t n = 0, m = 0;
  int error = AVERROR_INVALIDDATA;
  if (!AMediaFormat_getBuffer(format, "csd-0", &a, &n) || !a || !n) goto done;
  if (params->codec_id == AV_CODEC_ID_H264 &&
      (!AMediaFormat_getBuffer(format, "csd-1", &b, &m) || !b || !m)) goto done;
  if (n > INT_MAX / 2 || m > INT_MAX / 2 - AV_INPUT_BUFFER_PADDING_SIZE) goto done;
  params->extradata = av_mallocz(n + m + AV_INPUT_BUFFER_PADDING_SIZE);
  if (!params->extradata) {
    error = AVERROR(ENOMEM);
    goto done;
  }
  params->extradata_size = (int)(n + m);
  memcpy(params->extradata, a, n);
  if (m) memcpy(params->extradata + n, b, m);
  AVDictionary *options = NULL;
  error = av_dict_set_int(&options, "video_track_timescale", s->fps * 1000, 0);
  if (error >= 0) error = avformat_write_header(s->mux, &options);
  av_dict_free(&options);
  if (error >= 0) s->header = 1;
done:
  AMediaFormat_delete(format);
  return error;
}

static int write_sample(Encoder *s, size_t idx, AMediaCodecBufferInfo info) {
  if (info.flags & AMEDIACODEC_BUFFER_FLAG_CODEC_CONFIG || !info.size) return 0;
  if (!s->header || info.size < 0 || info.offset < 0 ||
      info.flags & AMEDIACODEC_BUFFER_FLAG_PARTIAL_FRAME) return AVERROR_INVALIDDATA;
  size_t size = 0;
  uint8_t *p = AMediaCodec_getOutputBuffer(s->codec, idx, &size);
  if (!p || (size_t)info.offset + info.size > size) return AVERROR_INVALIDDATA;
  // No B frames or frame drops: verify the encoder before assigning exact CFR ticks.
  int64_t frame = av_rescale_q(info.presentationTimeUs, AV_TIME_BASE_Q, av_make_q(1, s->fps));
  if (frame != s->received || frame >= s->sent) return AVERROR_INVALIDDATA;
  AVPacket *packet = s->packet;
  int error = av_new_packet(packet, info.size);
  if (error < 0) return error;
  memcpy(packet->data, p + info.offset, info.size);
  packet->stream_index = s->video->index;
  packet->pts = packet->dts = frame * 1000;
  packet->duration = 1000;
  if (info.flags & AMEDIACODEC_BUFFER_FLAG_KEY_FRAME) packet->flags |= AV_PKT_FLAG_KEY;
  error = av_interleaved_write_frame(s->mux, packet);
  if (error < 0) return error;
  s->received++;
  return s->mux->pb->error;
}

static int drain(Encoder *s, int64_t timeout) {
  AMediaCodecBufferInfo info = {0};
  ssize_t idx = AMediaCodec_dequeueOutputBuffer(s->codec, &info, timeout);
  if (idx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) return write_header(s);
  if (idx == AMEDIACODEC_INFO_TRY_AGAIN_LATER ||
      idx == AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED) return 0;
  if (idx < 0) return AVERROR_EXTERNAL;
  int error = write_sample(s, idx, info);
  if (AMediaCodec_releaseOutputBuffer(s->codec, idx, false) != AMEDIA_OK &&
      error >= 0) return AVERROR_EXTERNAL;
  if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) s->eos = 1;
  return error;
}

static int submit(Encoder *s, const uint8_t *pixels, const uint8_t *u, const uint8_t *v) {
  const int64_t deadline = av_gettime_relative() + 5000000;
  ssize_t idx;
  do {
    int error = drain(s, 0);
    if (error < 0) return error;
    if (s->eos) return AVERROR_INVALIDDATA;
    idx = AMediaCodec_dequeueInputBuffer(s->codec, 1000);
    if (av_gettime_relative() > deadline) return AVERROR(ETIMEDOUT);
  } while (idx == AMEDIACODEC_INFO_TRY_AGAIN_LATER);
  if (idx < 0) return AVERROR_EXTERNAL;
  size_t bytes = 0;
  if (pixels) {
    size_t capacity = 0;
    uint8_t *dst = AMediaCodec_getInputBuffer(s->codec, idx, &capacity);
    const int stride = s->stride, rows = s->rows, w = s->width, h = s->height;
    bytes = (size_t)stride * rows * 3 / 2;
    if (!dst || capacity < bytes) return AVERROR_INVALIDDATA;
    if (stride != w || rows != h) memset(dst, 0, bytes);
    for (int y = 0; y < h; y++) memcpy(dst + y * stride, pixels + y * w, w);
    uint8_t *uv = dst + stride * rows;
    for (int y = 0; y < h / 2; y++, u += w / 2, v += w / 2) {
      if (s->layout == I420) {
        memcpy(uv + y * stride / 2, u, w / 2);
        memcpy(uv + stride * rows / 4 + y * stride / 2, v, w / 2);
      } else {
        for (int x = 0; x < w / 2; x++) {
          uv[y * stride + x * 2] = u[x];
          uv[y * stride + x * 2 + 1] = v[x];
        }
      }
    }
  }
  int64_t pts = av_rescale_q(s->sent, av_make_q(1, s->fps), AV_TIME_BASE_Q);
  media_status_t result = AMediaCodec_queueInputBuffer(
      s->codec, idx, 0, bytes, pts, pixels ? 0 : AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
  if (result != AMEDIA_OK) return AVERROR_EXTERNAL;
  if (pixels) s->sent++;
  return 0;
}

int reveric_hw_push(void *state, const uint8_t *y, const uint8_t *u,
                    const uint8_t *v, int repeat) {
  Encoder *s = state;
  if (!s || !y || !u || !v || repeat < 1 || s->eos) return AVERROR(EINVAL);
  for (int i = 0; i < repeat; ++i) {
    int error = submit(s, y, u, v);
    if (error < 0) return error;
  }
  return 0;
}

int reveric_hw_finish(void *state) {
  Encoder *s = state;
  if (!s || !s->sent || s->eos) return AVERROR(EINVAL);
  int error = submit(s, NULL, NULL, NULL);
  if (error < 0) return error;
  const int64_t deadline = av_gettime_relative() + 10000000;
  while (!s->eos) {
    error = drain(s, 10000);
    if (error < 0) return error;
    if (av_gettime_relative() > deadline) return AVERROR(ETIMEDOUT);
  }
  if (s->received != s->sent || !s->header) return AVERROR_INVALIDDATA;
  error = av_write_trailer(s->mux);
  if (error < 0) return error;
  return avio_closep(&s->mux->pb);
}
