// 职责: 使用系统 FFmpeg 进程将 Compose 的 I420 帧提交给 NVENC 或 VAAPI。
// 关联文件:
//   lib/shared/services/compose/video_encoder.c
//   linux/ffmpeg/complete_kit.py
//   linux/CMakeLists.txt

#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <libavutil/error.h>
#include <libavutil/log.h>

// 打包的 FFmpegKit 8.1.2 禁用了 NVENC 和 VAAPI。独立进程可使用发行版
// 自带的驱动支持，避免把不同版本的 libav* 同时链接进 Flutter 进程。
// 保留现有 Compose 合成和 I420 输出，硬编收益仍需在具体显卡上实测。
enum { NVENC = 2, VAAPI = 3 };
static const char ffmpeg[] = "/usr/bin/ffmpeg";

typedef struct {
  pid_t child;
  int input;
  size_t area;
  const char *codec;
} Encoder;

static int64_t now_ms(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return (int64_t)time.tv_sec * 1000 + time.tv_nsec / 1000000;
}

static int wait_child(Encoder *encoder, int timeout_ms) {
  const int64_t deadline = now_ms() + timeout_ms;
  int status = 0;
  for (;;) {
    pid_t done = waitpid(encoder->child, &status, WNOHANG);
    if (done > 0) {
      encoder->child = -1;
      if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return 0;
      av_log(NULL, AV_LOG_ERROR, "%s exited with wait status %d\n",
             encoder->codec, status);
      return AVERROR_EXTERNAL;
    }
    if (done < 0 && errno != EINTR) {
      if (errno == ECHILD) encoder->child = -1;
      return AVERROR(errno);
    }
    if (now_ms() >= deadline) {
      av_log(NULL, AV_LOG_ERROR, "%s did not finish in %d ms\n",
             encoder->codec, timeout_ms);
      return AVERROR(ETIMEDOUT);
    }
    usleep(5000);
  }
}

void reveric_hw_dispose(void *state) {
  Encoder *encoder = state;
  if (!encoder) return;
  if (encoder->input >= 0) close(encoder->input);
  if (encoder->child > 0) {
    // 取消或写入失败时不再等待编码器排空，按本次启动的 PID 回收。
    kill(encoder->child, SIGKILL);
    while (waitpid(encoder->child, NULL, 0) < 0 && errno == EINTR) {}
  }
  free(encoder);
}

static int start(Encoder *encoder, char *const argv[], int input) {
  posix_spawn_file_actions_t actions;
  int error = posix_spawn_file_actions_init(&actions);
  if (error) return AVERROR(error);
  if (input >= 0) {
    error = posix_spawn_file_actions_adddup2(&actions, input, STDIN_FILENO);
  }
#if defined(__GLIBC__) && (__GLIBC__ * 100 + __GLIBC_MINOR__ >= 234)
  if (!error) error = posix_spawn_file_actions_addclosefrom_np(&actions, 3);
#endif
  if (!error) {
    pid_t child;
    error = posix_spawn(&child, ffmpeg, &actions, NULL, argv, environ);
    if (!error) encoder->child = child;
  }
  posix_spawn_file_actions_destroy(&actions);
  if (error) {
    av_log(NULL, AV_LOG_ERROR, "Cannot start %s for %s (errno %d)\n",
           ffmpeg, encoder->codec, error);
    if (error == ENOENT || error == EACCES || error == ENOEXEC) {
      return AVERROR_ENCODER_NOT_FOUND;
    }
    return AVERROR(error);
  }
  return 0;
}

// 探测时使用与正式任务相同的像素格式、分辨率、帧率、驱动和编码参数。
// 名称出现在 -encoders 中无法证明驱动和当前分辨率真的可用。
static int launch(Encoder *encoder, const char *path, int width, int height,
                  int fps, int bitrate, int hevc, int mode, int input) {
  char size[32], rate[16], bits[16], gop[16], timescale[16], color[80];
  snprintf(size, sizeof(size), "%dx%d", width, height);
  snprintf(rate, sizeof(rate), "%d", fps);
  snprintf(bits, sizeof(bits), "%d", bitrate);
  snprintf(gop, sizeof(gop), "%d", fps * 3);
  snprintf(timescale, sizeof(timescale), "%d", fps * 1000);
  snprintf(color, sizeof(color), "color=size=%s:rate=%s", size, rate);

  char *args[64] = {(char *)ffmpeg, "-hide_banner", "-loglevel", "error",
                    "-nostdin", "-y"};
  int n = 6;
  if (mode == VAAPI) {
    args[n++] = "-init_hw_device";
    args[n++] = "vaapi=gpu";
    args[n++] = "-filter_hw_device";
    args[n++] = "gpu";
  }
  if (path) {
    args[n++] = "-f";
    args[n++] = "rawvideo";
    args[n++] = "-pix_fmt";
    args[n++] = "yuv420p";
    args[n++] = "-s";
    args[n++] = size;
    args[n++] = "-framerate";
    args[n++] = rate;
    args[n++] = "-i";
    args[n++] = "pipe:0";
  } else {
    args[n++] = "-f";
    args[n++] = "lavfi";
    args[n++] = "-i";
    args[n++] = color;
    args[n++] = "-frames:v";
    args[n++] = "1";
  }
  if (mode == VAAPI) {
    args[n++] = "-vf";
    args[n++] = "format=nv12,hwupload";
  }
  char *options[] = {
      "-an", "-c:v", (char *)encoder->codec, "-b:v", bits, "-bf", "0",
      "-g", gop, "-color_range", "tv", "-colorspace", "bt709",
      "-color_primaries", "bt709", "-color_trc", "bt709",
      "-tag:v", hevc ? "hvc1" : "avc1", "-video_track_timescale", timescale,
      "-f", "mp4", (char *)(path ? path : "/dev/null"), NULL};
  for (size_t i = 0; i < sizeof(options) / sizeof(*options); ++i) {
    args[n++] = options[i];
  }
  return start(encoder, args, input);
}

int reveric_linux_open(void **out, const char *path, int width, int height,
                       int fps, int bitrate, int hevc, int mode) {
  if (!out || !path || path[0] != '/' || width <= 0 || height <= 0 ||
      fps < 1 || fps > 60 || bitrate <= 0 || (mode != NVENC && mode != VAAPI)) {
    return AVERROR(EINVAL);
  }
  *out = NULL;
  Encoder *encoder = calloc(1, sizeof(*encoder));
  if (!encoder) return AVERROR(ENOMEM);
  encoder->input = -1;
  encoder->area = (size_t)width * height;
  encoder->codec = mode == VAAPI ? (hevc ? "hevc_vaapi" : "h264_vaapi")
                                 : (hevc ? "hevc_nvenc" : "h264_nvenc");
  int status = launch(encoder, NULL, width, height, fps, bitrate, hevc, mode, -1);
  if (status < 0) goto failed;
  status = wait_child(encoder, 15000);
  if (status < 0) {
    if (status == AVERROR_EXTERNAL) status = AVERROR_ENCODER_NOT_FOUND;
    goto failed;
  }

  // MSG_NOSIGNAL 保证子进程异常退出只中止本次导出，不向整个应用发送 SIGPIPE。
  int pair[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, pair) < 0) {
    status = AVERROR(errno);
    goto failed;
  }
  encoder->input = pair[0];
  status = launch(encoder, path, width, height, fps, bitrate, hevc, mode, pair[1]);
  close(pair[1]);
  if (status < 0) goto failed;
  *out = encoder;
  return 0;

failed:
  reveric_hw_dispose(encoder);
  return status;
}

static int send_plane(int input, const uint8_t *data, size_t length) {
  int64_t deadline = now_ms() + 15000;
  while (length > 0) {
    ssize_t written = send(input, data, length, MSG_NOSIGNAL | MSG_DONTWAIT);
    if (written > 0) {
      data += written;
      length -= (size_t)written;
      continue;
    }
    if (written == 0) return AVERROR(EPIPE);
    if (errno != EAGAIN && errno != EINTR) return AVERROR(errno);
    const int remaining = (int)(deadline - now_ms());
    if (remaining <= 0) return AVERROR(ETIMEDOUT);
    struct pollfd fd = {.fd = input, .events = POLLOUT};
    int ready = poll(&fd, 1, remaining);
    if (ready == 0) return AVERROR(ETIMEDOUT);
    if (ready < 0 && errno != EINTR) return AVERROR(errno);
  }
  return 0;
}

int reveric_hw_push(void *state, const uint8_t *y, const uint8_t *u,
                    const uint8_t *v, int repeat) {
  Encoder *encoder = state;
  if (!encoder || encoder->input < 0 || !y || !u || !v || repeat < 1) {
    return AVERROR(EINVAL);
  }
  for (int i = 0; i < repeat; ++i) {
    int status = send_plane(encoder->input, y, encoder->area);
    if (!status) status = send_plane(encoder->input, u, encoder->area / 4);
    if (!status) status = send_plane(encoder->input, v, encoder->area / 4);
    if (status < 0) {
      av_log(NULL, AV_LOG_ERROR, "Failed to send frame to %s (%d)\n",
             encoder->codec, status);
      return status;
    }
  }
  return 0;
}

int reveric_hw_finish(void *state) {
  Encoder *encoder = state;
  if (!encoder || encoder->input < 0) return AVERROR(EINVAL);
  close(encoder->input);
  encoder->input = -1;
  return wait_child(encoder, 30000);
}
