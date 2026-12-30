// 职责: 为 Windows 合成导出配置 FFmpegKit 的 Media Foundation 硬件编码器。
// 关联文件:
//   lib/shared/services/compose/video_encoder.c

#ifndef REVERIC_WINDOWS_ENCODER_H_
#define REVERIC_WINDOWS_ENCODER_H_

#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavutil/opt.h>

// 复用 Compose 的 NV12 输入、时间戳和 MP4 封装，避免另起一套平台导出逻辑。
// *_mf 默认会选软件 MFT。强制硬件枚举后，设备不可用会在 avcodec_open2
// 返回 ENOSYS，调用方只能在开始写入前重新选择整个任务的编码器。
static int configure_mf(AVCodecContext *codec, int bitrate) {
  if (!codec || !codec->priv_data || bitrate <= 0) {
    return AVERROR(EINVAL);
  }
  codec->bit_rate = bitrate;
  int result = av_opt_set_int(codec->priv_data, "hw_encoding", 1, 0);
  if (result < 0) {
    return result;
  }
  // 固定帧率，避免部分硬件按实时采集模式自行丢帧。
  result = av_opt_set(codec->priv_data, "scenario", "camera_record", 0);
  if (result < 0) {
    return result;
  }
  return av_opt_set(codec->priv_data, "rate_control", "cbr", 0);
}

// Intel HEVC MFT 实测会省略 SPS 色彩描述，仅写 MP4 colr 仍会被解码器
// 识别为 unknown。同步修改参数集，使其和输入的 BT.709 有限范围像素一致。
static int configure_mf_metadata(AVBSFContext **context, AVStream *stream) {
  int result = av_bsf_list_parse_str(
      "hevc_metadata=colour_primaries=1:transfer_characteristics=1:"
      "matrix_coefficients=1:video_full_range_flag=0", context);
  if (result < 0) return result;
  AVBSFContext *filter = *context;
  filter->time_base_in = stream->time_base;
  result = avcodec_parameters_copy(filter->par_in, stream->codecpar);
  if (result < 0) return result;
  result = av_bsf_init(filter);
  if (result < 0) return result;
  return avcodec_parameters_copy(stream->codecpar, filter->par_out);
}

#endif  // REVERIC_WINDOWS_ENCODER_H_
