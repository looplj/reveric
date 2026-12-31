// 职责: 按展示时间取帧，用 D3D11 转色缩放后发布共享纹理或直接写入编码器 NV12 缓冲。
// 关联文件:
//   windows/runner/compose_textures.h
//   lib/shared/services/compose/texture_source.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/video_encoder.c

#include "compose_textures.h"

#include <d3d10_1.h>
#include <d3d11_1.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_texture_registrar.h>

#include <array>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <new>
#include <thread>

#include "utils.h"

extern "C" __declspec(dllimport) int reveric_video_acquire_nv12(
    int64_t token, int width, int height, uint8_t** data);
extern "C" __declspec(dllimport) void reveric_video_release_nv12(int64_t token);

namespace {
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Args = flutter::EncodableMap;
using Reply = std::unique_ptr<flutter::MethodResult<Value>>;
using Registrar = FlutterDesktopTextureRegistrarRef;

#define CHECK_HR(call)                   \
  do {                                   \
    const HRESULT status = (call);       \
    if (FAILED(status)) return status;   \
  } while (0)

template <class T>
T Argument(const Args& args, const char* name, T fallback = T{}) {
  const auto it = args.find(Value(name));
  if (it != args.end()) {
    if (const auto* value = std::get_if<T>(&it->second)) return *value;
  }
  return fallback;
}

int64_t Integer(const Args& args, const char* name) {
  return Argument<int64_t>(args, name, Argument<int32_t>(args, name, -1));
}

void Fail(const Reply& reply, const std::string& method, HRESULT hr) {
  const char* code = "video_texture";
  switch (hr) {
    case MF_E_UNSUPPORTED_BYTESTREAM_TYPE:
    case MF_E_TOPO_CODEC_NOT_FOUND:
    case MF_E_INVALIDMEDIATYPE:
    case MF_E_UNSUPPORTED_FORMAT:
    case MF_E_UNSUPPORTED_D3D_TYPE:
    case DXGI_ERROR_UNSUPPORTED:
    case E_NOINTERFACE:
    case E_NOTIMPL:
      code = "video_texture_unsupported";
      break;
    case MF_E_HW_MFT_FAILED_START_STREAMING:
    case MF_E_SAMPLEALLOCATOR_EMPTY:
    case E_OUTOFMEMORY:
    case DXGI_ERROR_NOT_CURRENTLY_AVAILABLE:
      code = "video_texture_busy";
      break;
  }
  char error[64];
  std::snprintf(error, sizeof(error), " failed (HRESULT 0x%08lX)",
                static_cast<unsigned long>(hr));
  reply->Error(code, "D3D11 video " + method + error);
}

// Windows N 可能没有媒体组件。按需加载，避免进程在显示启动窗口前就退出。
template <class T>
T Resolve(HMODULE module, const char* name) {
  FARPROC address = module ? GetProcAddress(module, name) : nullptr;
  T result;
  static_assert(sizeof(result) == sizeof(address));
  std::memcpy(&result, &address, sizeof(result));
  return result;
}

struct MediaFoundation {
  HMODULE platform = LoadLibraryExW(L"mfplat.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  HMODULE reader = LoadLibraryExW(L"mfreadwrite.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  decltype(&MFStartup) startup = Resolve<decltype(startup)>(platform, "MFStartup");
  decltype(&MFShutdown) shutdown = Resolve<decltype(shutdown)>(platform, "MFShutdown");
  decltype(&MFCreateAttributes) attributes =
      Resolve<decltype(attributes)>(platform, "MFCreateAttributes");
  decltype(&MFCreateMediaType) media_type =
      Resolve<decltype(media_type)>(platform, "MFCreateMediaType");
  decltype(&MFCreateDXGIDeviceManager) manager =
      Resolve<decltype(manager)>(platform, "MFCreateDXGIDeviceManager");
  decltype(&MFCreateSourceReaderFromURL) open =
      Resolve<decltype(open)>(reader, "MFCreateSourceReaderFromURL");
  HRESULT status = startup && shutdown && attributes && media_type && manager && open
                       ? startup(MF_VERSION, MFSTARTUP_FULL)
                       : E_NOTIMPL;

  ~MediaFoundation() {
    if (SUCCEEDED(status)) shutdown();
    if (reader) FreeLibrary(reader);
    if (platform) FreeLibrary(platform);
  }
};

// 每槽固定一个 Flutter 纹理 ID 和 DXGI 句柄，避免在同一个 EGL surface
// 上换绑。Dart 在复用一组槽之前统一确认采样完成。普通播放仍由 FVP 驱动。
struct Surface {
  int64_t id = -1;
  ComPtr<ID3D11VideoProcessorOutputView> output;
  ComPtr<ID3D11Texture2D> texture;
  FlutterDesktopGpuSurfaceDescriptor info{};

  int64_t Register(Registrar registrar) {
    FlutterDesktopTextureInfo config{};
    config.type = kFlutterDesktopGpuSurfaceTexture;
    auto& gpu = config.gpu_surface_config;
    gpu.struct_size = sizeof(gpu);
    gpu.type = kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle;
    gpu.user_data = this;
    gpu.callback = [](size_t, size_t, void* data)
        -> const FlutterDesktopGpuSurfaceDescriptor* {
      return &static_cast<Surface*>(data)->info;
    };
    return FlutterDesktopTextureRegistrarRegisterExternalTexture(registrar, &config);
  }
};

using Clock = std::chrono::steady_clock;

int64_t Micros(Clock::duration duration) {
  return std::chrono::duration_cast<std::chrono::microseconds>(duration).count();
}

enum class Conversion { ToRgb, FromRgb, Nv12 };

struct VideoPass {
  ComPtr<ID3D11VideoProcessorEnumerator> formats;
  ComPtr<ID3D11VideoProcessor> processor;
};

// 直出和外部纹理可在同一个解码会话中交替出现。直出不复用尚在 Flutter
// 采样的槽，也不改变它们的尺寸、处理器状态或回绕顺序。
struct Nv12Output {
  UINT width = 0, height = 0;
  VideoPass to_rgb, to_nv12;
  ComPtr<ID3D11VideoProcessorOutputView> rgb_view, nv12_view;
  ComPtr<ID3D11Texture2D> rgb, nv12, staging;
};

class Decoder {
 public:
  explicit Decoder(Registrar registrar) : registrar_(registrar) {}
  ~Decoder() { ReleaseSlots(); }

  int64_t texture_id() const { return slots_[active_]->id; }

  HRESULT Open(const MediaFoundation& mf, IDXGIAdapter* adapter, const Args& args) {
    if (!adapter) return DXGI_ERROR_UNSUPPORTED;
    CHECK_HR(mf.status);
    const auto path = Utf16FromUtf8(Argument<std::string>(args, "path"));
    const auto width = Integer(args, "width");
    const auto height = Integer(args, "height");
    const auto rotation = Integer(args, "rotation");
    const double fps = Argument<double>(args, "fps");
    const bool drive_path = path.size() > 2 && path[1] == L':' &&
                            (path[2] == L'\\' || path[2] == L'/');
    if ((!drive_path && path.rfind(L"\\\\", 0) != 0) ||
        width <= 0 || height <= 0 || width > 16384 ||
        height > 16384 || !std::isfinite(fps) || fps <= 0 || fps > 1000 ||
        rotation % 90 != 0) {
      return E_INVALIDARG;
    }
    // 旋转在 Dart 快照时统一执行。解码器与共享纹理都用源文件方向。
    width_ = static_cast<UINT>(rotation % 180 ? height : width);
    height_ = static_cast<UINT>(rotation % 180 ? width : height);
    rotated_ = rotation != 0;
    vfr_ = Argument<bool>(args, "vfr");
    bt709_ = Argument<bool>(args, "bt709");
    full_range_ = Argument<bool>(args, "fullRange");
    frame_ticks_ = std::llround(10000000.0 / fps);
    const bool ten_bit = Argument<bool>(args, "tenBit");
    format_ = ten_bit ? DXGI_FORMAT_P010 : DXGI_FORMAT_NV12;

    CHECK_HR(D3D11CreateDevice(
        adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
        nullptr, 0, D3D11_SDK_VERSION, &device_, nullptr, &context_));
    ComPtr<ID3D10Multithread> protection;
    CHECK_HR(context_.As(&protection));
    protection->SetMultithreadProtected(TRUE);
    CHECK_HR(device_.As(&video_));
    CHECK_HR(context_.As(&processor_context_));
    UINT token = 0;
    CHECK_HR(mf.manager(&token, &manager_));
    CHECK_HR(manager_->ResetDevice(device_.Get(), token));
    ComPtr<IMFAttributes> attrs;
    CHECK_HR(mf.attributes(&attrs, 3));
    CHECK_HR(attrs->SetUnknown(MF_SOURCE_READER_D3D_MANAGER, manager_.Get()));
    CHECK_HR(attrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE));
    CHECK_HR(attrs->SetUINT32(MF_READWRITE_D3D_OPTIONAL, FALSE));
    CHECK_HR(mf.open(path.c_str(), attrs.Get(), &reader_));
    CHECK_HR(reader_->SetStreamSelection(
        static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE));
    CHECK_HR(reader_->SetStreamSelection(kVideo, TRUE));
    ComPtr<IMFMediaType> type;
    CHECK_HR(mf.media_type(&type));
    CHECK_HR(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video));
    CHECK_HR(type->SetGUID(MF_MT_SUBTYPE, ten_bit ? MFVideoFormat_P010
                                                 : MFVideoFormat_NV12));
    CHECK_HR(reader_->SetCurrentMediaType(kVideo, nullptr, type.Get()));
    D3D11_TEXTURE2D_DESC sync{};
    sync.Width = sync.Height = sync.ArraySize = sync.MipLevels = sync.SampleDesc.Count = 1;
    sync.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    CHECK_HR(device_->CreateTexture2D(&sync, nullptr, &sync_pixel_));
    const D3D11_QUERY_DESC event{D3D11_QUERY_EVENT, 0};
    return device_->CreateQuery(&event, &ready_);
  }

  HRESULT Read(const Args& args) {
    const auto time_us = Integer(args, "timeUs");
    const auto slot = Integer(args, "slot");
    const auto width = Integer(args, "targetWidth");
    const auto height = Integer(args, "targetHeight");
    if (time_us < 0 || time_us > INT64_MAX / 10 || slot < 0 ||
        slot >= static_cast<int64_t>(slots_.size()) ||
        width <= 0 || width > width_ || height <= 0 || height > height_) {
      return E_INVALIDARG;
    }
    const auto index = static_cast<size_t>(slot);
    const bool resize = width != output_width_ || height != output_height_;
    if (resize || !slots_[index]) {
      const auto start = Clock::now();
      // 尺寸切换前 Dart 已等旧组采样完成。仅重建输出，保留解码游标、
      // 当前样本和 VFR 预读样本，使同一时间戳也能重新按目标尺寸发布。
      if (resize) {
        if (index != 0) {
          return E_INVALIDARG;
        }
        ReleaseSlots();
        output_width_ = static_cast<UINT>(width);
        output_height_ = static_cast<UINT>(height);
        CHECK_HR(CreatePass(preview_, output_width_, output_height_, Conversion::ToRgb));
      }
      CHECK_HR(CreateSlot(index));
      setup_ += Clock::now() - start;
    }
    active_ = index;
    CHECK_HR(Select(time_us * 10));
    return Publish(current_.Get());
  }

  HRESULT ReadNV12(const Args& args);

  // 仅在关闭时返回工作线程上的计时。NV12 的 Map 等待不涉及跨设备查询。
  Value Timings() const {
    return Value(Args{
        {Value("nativeSeekUs"), Value(Micros(seek_))},
        {Value("nativeSeekCount"), Value(seeks_)},
        {Value("nativeSampleUs"), Value(Micros(sample_time_))},
        {Value("nativeSampleCount"), Value(samples_)},
        {Value("nativeSetupUs"), Value(Micros(setup_))},
        {Value("nativeSubmitUs"), Value(Micros(submit_))},
        {Value("nativeWaitUs"), Value(Micros(wait_))},
        {Value("nativeNV12MapUs"), Value(Micros(nv12_map_))},
        {Value("nativeNV12CopyUs"), Value(Micros(nv12_copy_))},
        {Value("nativeNV12Frames"), Value(nv12_frames_)},
        {Value("nativeSingleBltFrames"), Value(single_blt_frames_)},
        {Value("nativeDoubleBltFrames"), Value(double_blt_frames_)},
        {Value("nativeColorRejects"), Value(color_rejects_)},
        {Value("nativeScaledFrames"), Value(scaled_frames_)},
        {Value("nativeFrames"), Value(frames_)},
    });
  }

 private:
  Clock::duration seek_{}, sample_time_{}, setup_{}, submit_{}, wait_{};
  Clock::duration nv12_map_{}, nv12_copy_{};
  int64_t seeks_ = 0, samples_ = 0, frames_ = 0, scaled_frames_ = 0;
  int64_t nv12_frames_ = 0, single_blt_frames_ = 0, double_blt_frames_ = 0;
  int64_t color_rejects_ = 0;

  HRESULT Select(int64_t target) {
    if (target == last_request_) {
      return S_OK;
    }
    if (!vfr_) current_.Reset();
    const auto deadline = GetTickCount64() + 10000;
    // Dart 只让起点为零的素材走该通道。MF 读取含 B 帧的 MP4 时可能保留
    // 重排延迟，例如 24 fps 的首帧 PTS 为 833333 个 100 ns。第一次
    // 请求即使是跳转，也要先从头取样建立时间原点，不能用固定帧数推算。
    if (last_request_ < 0) {
      CHECK_HR(NextSample(deadline));
      if (!pending_) return MF_E_INVALID_TIMESTAMP;
      origin_ = pending_pts_;
      pending_pts_ = 0;
    }
    if (target < last_request_ || target - last_request_ > frame_ticks_ * 12) {
      pending_.Reset();
      current_.Reset();
      PROPVARIANT position{};
      position.vt = VT_I8;
      // SetCurrentPosition 接收剪辑时间。把样本偏移也加进来会让末帧越界。
      position.hVal.QuadPart = target;
      const auto start = Clock::now();
      CHECK_HR(reader_->SetCurrentPosition(GUID_NULL, position));
      seek_ += Clock::now() - start;
      ++seeks_;
      ended_ = false;
    }
    // VFR 使用下一帧的 PTS 划分展示区间，保留该样本供后续请求消费。
    // CFR 容忍封装时基的量化误差，不能把跳过目标的下一帧写入缓存。
    while (!ended_ || pending_) {
      CHECK_HR(NextSample(deadline));
      if (!pending_) break;
      if (vfr_ && pending_pts_ > target + 5) break;
      if (!vfr_ && pending_pts_ - target > frame_ticks_ / 3) {
        return MF_E_INVALID_TIMESTAMP;
      }
      if (vfr_ || target - pending_pts_ <= frame_ticks_ / 3) {
        current_ = std::move(pending_);
        if (!vfr_ || pending_pts_ >= target) break;
      } else {
        pending_.Reset();
      }
    }
    // VFR 的多次请求能命中同一帧。仍写入指定槽，避免跨组读取旧槽。
    if (!current_) return MF_E_INVALID_TIMESTAMP;
    last_request_ = target;
    return S_OK;
  }

  HRESULT NextSample(ULONGLONG deadline) {
    while (!pending_ && !ended_) {
      if (GetTickCount64() >= deadline) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
      DWORD flags = 0;
      const auto start = Clock::now();
      CHECK_HR(reader_->ReadSample(kVideo, 0, nullptr, &flags, &pending_pts_,
                                   &pending_));
      sample_time_ += Clock::now() - start;
      ++samples_;
      if (flags & MF_SOURCE_READERF_ERROR) return E_FAIL;
      ended_ = (flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0;
      pending_pts_ -= origin_;
    }
    return S_OK;
  }

  void ReleaseSlots() {
    // Flutter 可能仍在 raster 线程打开句柄，等待异步注销再释放它。
    for (auto& slot : slots_) {
      if (!slot) {
        continue;
      }
      const auto texture_id = slot->id;
      FlutterDesktopTextureRegistrarUnregisterExternalTexture(
          registrar_, texture_id,
          [](void* data) { delete static_cast<Surface*>(data); }, slot.release());
    }
  }

  HRESULT CreatePass(VideoPass& pass, UINT width, UINT height, Conversion mode);
  HRESULT VerifyConversion(UINT width, UINT height);
  HRESULT ConfigureNV12(UINT width, UINT height, bool single);
  HRESULT Blit(const VideoPass& pass, ID3D11Texture2D* source, UINT slice,
               ID3D11VideoProcessorOutputView* output);
  HRESULT SampleTexture(IMFSample* sample, ComPtr<ID3D11Texture2D>& texture,
                        UINT* slice);
  HRESULT PrepareNV12(UINT width, UINT height);
  HRESULT SubmitNV12(ID3D11Texture2D* texture, UINT slice);
  HRESULT CreateSlot(size_t index);
  HRESULT Publish(IMFSample* sample);

  static constexpr DWORD kVideo =
      static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  Registrar registrar_;
  size_t active_ = 0;
  UINT width_ = 0, height_ = 0;
  UINT output_width_ = 0, output_height_ = 0;
  DXGI_FORMAT format_ = DXGI_FORMAT_UNKNOWN;
  bool vfr_ = false, ended_ = false, rotated_ = false;
  bool bt709_ = false, full_range_ = false;
  int64_t frame_ticks_ = 0, last_request_ = -1;
  LONGLONG origin_ = 0, pending_pts_ = 0;
  std::array<std::unique_ptr<Surface>, 3> slots_{};
  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11DeviceContext> context_;
  ComPtr<ID3D11VideoDevice> video_;
  ComPtr<ID3D11VideoContext> processor_context_;
  VideoPass preview_;
  Nv12Output direct_;
  ComPtr<ID3D11Texture2D> sync_pixel_;
  ComPtr<ID3D11Query> ready_;
  ComPtr<IMFDXGIDeviceManager> manager_;
  ComPtr<IMFSourceReader> reader_;
  ComPtr<IMFSample> pending_, current_;
};

HRESULT Decoder::CreatePass(VideoPass& pass, UINT width, UINT height,
                            Conversion mode) {
  const bool pack = mode == Conversion::FromRgb;
  pass = {};
  D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc{};
  desc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  desc.InputWidth = pack ? width : width_;
  desc.InputHeight = pack ? height : height_;
  desc.OutputWidth = width;
  desc.OutputHeight = height;
  desc.InputFrameRate = desc.OutputFrameRate = {
      10000000, static_cast<UINT>(frame_ticks_)};
  desc.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
  CHECK_HR(video_->CreateVideoProcessorEnumerator(&desc, &pass.formats));
  constexpr auto bgra = DXGI_FORMAT_B8G8R8A8_UNORM;
  UINT input_flags = 0, output_flags = 0;
  CHECK_HR(pass.formats->CheckVideoProcessorFormat(pack ? bgra : format_,
                                                    &input_flags));
  CHECK_HR(pass.formats->CheckVideoProcessorFormat(
      mode == Conversion::ToRgb ? bgra : DXGI_FORMAT_NV12,
      &output_flags));
  if (!(input_flags & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_INPUT) ||
      !(output_flags & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_OUTPUT)) {
    return DXGI_ERROR_UNSUPPORTED;
  }
  CHECK_HR(video_->CreateVideoProcessor(pass.formats.Get(), 0, &pass.processor));
  auto* processor = pass.processor.Get();
  processor_context_->VideoProcessorSetStreamAutoProcessingMode(
      processor, 0, FALSE);
  processor_context_->VideoProcessorSetStreamFrameFormat(
      processor, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  const RECT crop{0, 0, static_cast<LONG>(desc.InputWidth),
                  static_cast<LONG>(desc.InputHeight)};
  processor_context_->VideoProcessorSetStreamSourceRect(processor, 0, TRUE, &crop);
  const RECT dest{0, 0, static_cast<LONG>(width), static_cast<LONG>(height)};
  processor_context_->VideoProcessorSetStreamDestRect(processor, 0, TRUE, &dest);
  if (mode == Conversion::Nv12) {
    ComPtr<ID3D11VideoProcessorEnumerator1> formats;
    ComPtr<ID3D11VideoContext1> context;
    CHECK_HR(pass.formats.As(&formats));
    CHECK_HR(processor_context_.As(&context));
    const auto input = bt709_
        ? (full_range_ ? DXGI_COLOR_SPACE_YCBCR_FULL_G22_LEFT_P709
                       : DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709)
        : (full_range_ ? DXGI_COLOR_SPACE_YCBCR_FULL_G22_LEFT_P601
                       : DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P601);
    constexpr auto output = DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709;
    BOOL supported = FALSE;
    CHECK_HR(formats->CheckVideoProcessorFormatConversion(
        DXGI_FORMAT_NV12, input, DXGI_FORMAT_NV12, output, &supported));
    if (!supported) return DXGI_ERROR_UNSUPPORTED;
    context->VideoProcessorSetStreamColorSpace1(processor, 0, input);
    context->VideoProcessorSetOutputColorSpace1(processor, output);
    return S_OK;
  }
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE input{};
  input.YCbCr_Matrix = !pack && bt709_ ? 1 : 0;
  input.Nominal_Range = pack || full_range_
                            ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255
                            : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
  processor_context_->VideoProcessorSetStreamColorSpace(processor, 0, &input);
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE output{};
  output.YCbCr_Matrix = pack ? 1 : 0;
  output.Nominal_Range = pack ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235
                              : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
  processor_context_->VideoProcessorSetOutputColorSpace(processor, &output);
  processor_context_->VideoProcessorSetOutputAlphaFillMode(
      processor, D3D11_VIDEO_PROCESSOR_ALPHA_FILL_MODE_OPAQUE, 0);

  return S_OK;
}

HRESULT Decoder::CreateSlot(size_t index) {
  auto slot = std::make_unique<Surface>();
  D3D11_TEXTURE2D_DESC texture{};
  texture.Width = output_width_;
  texture.Height = output_height_;
  texture.MipLevels = texture.ArraySize = texture.SampleDesc.Count = 1;
  texture.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  texture.Usage = D3D11_USAGE_DEFAULT;
  texture.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  texture.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
  CHECK_HR(device_->CreateTexture2D(&texture, nullptr, &slot->texture));
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC view{};
  view.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  CHECK_HR(video_->CreateVideoProcessorOutputView(
      slot->texture.Get(), preview_.formats.Get(), &view, &slot->output));
  ComPtr<IDXGIResource> resource;
  CHECK_HR(slot->texture.As(&resource));
  auto& info = slot->info;
  info.struct_size = sizeof(info);
  info.width = info.visible_width = output_width_;
  info.height = info.visible_height = output_height_;
  info.format = kFlutterDesktopPixelFormatBGRA8888;
  CHECK_HR(resource->GetSharedHandle(&info.handle));
  slot->id = slot->Register(registrar_);
  if (slot->id < 0) return DXGI_ERROR_UNSUPPORTED;
  slots_[index] = std::move(slot);
  return S_OK;
}

HRESULT Decoder::SampleTexture(IMFSample* sample, ComPtr<ID3D11Texture2D>& texture,
                               UINT* slice) {
  ComPtr<IMFMediaBuffer> buffer;
  CHECK_HR(sample->GetBufferByIndex(0, &buffer));
  ComPtr<IMFDXGIBuffer> gpu;
  CHECK_HR(buffer.As(&gpu));
  CHECK_HR(gpu->GetResource(IID_PPV_ARGS(&texture)));
  D3D11_TEXTURE2D_DESC desc{};
  texture->GetDesc(&desc);
  // DXVA 解码面可向上对齐。只采样可见区域，拒绝解码器改变格式后的旧配置。
  if (desc.Format != format_ || desc.Width < width_ || desc.Height < height_ ||
      desc.MipLevels != 1) {
    return MF_E_UNSUPPORTED_D3D_TYPE;
  }
  return gpu->GetSubresourceIndex(slice);
}

HRESULT Decoder::Blit(const VideoPass& pass, ID3D11Texture2D* source,
                      UINT slice, ID3D11VideoProcessorOutputView* output) {
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC view{};
  view.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  view.Texture2D.ArraySlice = slice;
  ComPtr<ID3D11VideoProcessorInputView> input;
  CHECK_HR(video_->CreateVideoProcessorInputView(
      source, pass.formats.Get(), &view, &input));
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.pInputSurface = input.Get();
  return processor_context_->VideoProcessorBlt(pass.processor.Get(), output, 0,
                                                1, &stream);
}

HRESULT Decoder::Publish(IMFSample* sample) {
  const auto submit_start = Clock::now();
  auto& slot = slots_[active_];
  ComPtr<ID3D11Texture2D> texture;
  UINT slice;
  CHECK_HR(SampleTexture(sample, texture, &slice));
  CHECK_HR(Blit(preview_, texture.Get(), slice, slot->output.Get()));

  // Flutter/ANGLE 在另一个设备上读取共享纹理。Intel Iris Xe 和 MX330
  // 实测只在 VideoProcessorBlt 后查询 EVENT 仍可能读到旧帧。用一次
  // GPU 内的单像素复制让查询依赖转色结果，无需回读 CPU 或复制整帧。
  const D3D11_BOX pixel{0, 0, 0, 1, 1, 1};
  context_->CopySubresourceRegion(sync_pixel_.Get(), 0, 0, 0, 0,
                                  slot->texture.Get(), 0, &pixel);
  // 每个解码器的写入是串行的，一个查询即可保护全部槽的转色完成。
  context_->End(ready_.Get());
  context_->Flush();
  const auto wait_start = Clock::now();
  submit_ += wait_start - submit_start;
  const auto start = GetTickCount64();
  HRESULT result;
  while ((result = context_->GetData(ready_.Get(), nullptr, 0,
                                     D3D11_ASYNC_GETDATA_DONOTFLUSH)) == S_FALSE) {
    const auto elapsed = GetTickCount64() - start;
    if (elapsed >= 5000) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    if (elapsed > 0) {
      Sleep(1);
    } else {
      SwitchToThread();
    }
  }
  wait_ += Clock::now() - wait_start;
  CHECK_HR(result);
  ++frames_;
  if (width_ != output_width_ || height_ != output_height_) {
    ++scaled_frames_;
  }
  return FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
             registrar_, slot->id) ? S_OK : E_FAIL;
}

// 只允许新的视频处理器格式组合不受支持时走原路径。解码、设备丢失、
// 缓冲区失效和显存错误需保留原始失败，不能把错误误判为一次可用的回退。
bool UnsupportedNV12(HRESULT hr) {
  return hr == DXGI_ERROR_UNSUPPORTED || hr == E_NOTIMPL ||
         hr == E_NOINTERFACE || hr == E_INVALIDARG;
}

// 个别驱动会接受同格式 Blt 却原样复制 YUV。每次建立输出时用相同的
// 尺寸和处理器检查绿、红、黑、白条带，覆盖矩阵和范围，不依赖首帧内容。
HRESULT Decoder::VerifyConversion(UINT width, UINT height) {
  if (width_ < 16 || height_ < 16 || width < 16 || height < 16 ||
      (width_ | height_) % 2 != 0) {
    return DXGI_ERROR_UNSUPPORTED;
  }
  struct Patch { uint8_t y, u, v; };
  constexpr Patch expected[] = {{173, 42, 26}, {63, 102, 240},
                                {16, 128, 128}, {235, 128, 128}};
  constexpr Patch limited601[] = {{145, 54, 34}, {81, 90, 240},
                                  {16, 128, 128}, {235, 128, 128}};
  constexpr Patch full601[] = {{150, 44, 21}, {76, 85, 255},
                               {0, 128, 128}, {255, 128, 128}};
  constexpr Patch full709[] = {{182, 30, 12}, {54, 99, 255},
                               {0, 128, 128}, {255, 128, 128}};
  const auto* bars = full_range_ ? (bt709_ ? full709 : full601)
                                  : (bt709_ ? expected : limited601);
  ComPtr<ID3D11Texture2D> input;
  {
    const size_t area = static_cast<size_t>(width_) * height_;
    std::unique_ptr<uint8_t[]> pixels(new (std::nothrow) uint8_t[area * 3 / 2]);
    if (!pixels) return E_OUTOFMEMORY;
    for (UINT row = 0; row < height_ / 2; ++row) {
      const auto& bar = bars[row * 8 / height_];
      std::memset(pixels.get() + 2 * row * width_, bar.y, 2 * width_);
      auto* uv = pixels.get() + area + row * width_;
      for (UINT x = 0; x < width_; x += 2) {
        uv[x] = bar.u;
        uv[x + 1] = bar.v;
      }
    }
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = width_;
    desc.Height = height_;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_NV12;
    desc.Usage = D3D11_USAGE_DEFAULT;
    D3D11_SUBRESOURCE_DATA data{pixels.get(), width_, 0};
    CHECK_HR(device_->CreateTexture2D(&desc, &data, &input));
  }
  CHECK_HR(Blit(direct_.to_nv12, input.Get(), 0, direct_.nv12_view.Get()));
  context_->CopyResource(direct_.staging.Get(), direct_.nv12.Get());
  D3D11_MAPPED_SUBRESOURCE mapped{};
  CHECK_HR(context_->Map(direct_.staging.Get(), 0, D3D11_MAP_READ, 0, &mapped));
  const auto* src = static_cast<const uint8_t*>(mapped.pData);
  const size_t pitch = mapped.RowPitch;
  bool valid = src && pitch >= width;
  const UINT x = (width / 2) & ~1u;
  for (UINT i = 0; valid && i < 4; ++i) {
    const UINT y = height * (2 * i + 1) / 8;
    const auto* uv = src + (height + y / 2) * pitch + x;
    valid = std::abs(src[y * pitch + x] - expected[i].y) <= 4 &&
            std::abs(uv[0] - expected[i].u) <= 4 &&
            std::abs(uv[1] - expected[i].v) <= 4;
  }
  context_->Unmap(direct_.staging.Get(), 0);
  if (!valid) {
    ++color_rejects_;
    return DXGI_ERROR_UNSUPPORTED;
  }
  return S_OK;
}

HRESULT Decoder::ConfigureNV12(UINT width, UINT height, bool single) {
  direct_.nv12_view.Reset();
  CHECK_HR(CreatePass(direct_.to_nv12, width, height,
                      single ? Conversion::Nv12 : Conversion::FromRgb));
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET;
  desc.Format = DXGI_FORMAT_NV12;
  if (!direct_.nv12) {
    CHECK_HR(device_->CreateTexture2D(&desc, nullptr, &direct_.nv12));
  }
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC view{};
  view.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  CHECK_HR(video_->CreateVideoProcessorOutputView(
      direct_.nv12.Get(), direct_.to_nv12.formats.Get(), &view,
      &direct_.nv12_view));
  if (single) return VerifyConversion(width, height);

  CHECK_HR(CreatePass(direct_.to_rgb, width, height, Conversion::ToRgb));
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.BindFlags |= D3D11_BIND_SHADER_RESOURCE;
  CHECK_HR(device_->CreateTexture2D(&desc, nullptr, &direct_.rgb));
  return video_->CreateVideoProcessorOutputView(
      direct_.rgb.Get(), direct_.to_rgb.formats.Get(), &view, &direct_.rgb_view);
}

HRESULT Decoder::PrepareNV12(UINT width, UINT height) {
  if (direct_.width == width && direct_.height == height) {
    return S_OK;
  }
  direct_ = {};
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  desc.Format = DXGI_FORMAT_NV12;
  CHECK_HR(device_->CreateTexture2D(&desc, nullptr, &direct_.staging));

  // 解码面已是等尺寸的 BT.709 限幅 NV12 时，仅复制可见区域。
  if (!bt709_ || full_range_ || width != width_ || height != height_) {
    const HRESULT hr = ConfigureNV12(width, height, true);
    if (UnsupportedNV12(hr)) {
      CHECK_HR(ConfigureNV12(width, height, false));
    } else {
      CHECK_HR(hr);
    }
  }
  direct_.width = width;
  direct_.height = height;
  return S_OK;
}

HRESULT Decoder::SubmitNV12(ID3D11Texture2D* texture, UINT slice) {
  if (!direct_.nv12) {
    const D3D11_BOX box{0, 0, 0, width_, height_, 1};
    context_->CopySubresourceRegion(direct_.staging.Get(), 0, 0, 0, 0,
                                    texture, slice, &box);
    return S_OK;
  }
  if (!direct_.rgb) {
    const HRESULT hr = Blit(direct_.to_nv12, texture, slice, direct_.nv12_view.Get());
    if (UnsupportedNV12(hr)) {
      // 有的驱动支持普通纹理却不接受解码面。保留当前样本，原地重试一次。
      CHECK_HR(ConfigureNV12(direct_.width, direct_.height, false));
    } else {
      CHECK_HR(hr);
      ++single_blt_frames_;
    }
  }
  if (direct_.rgb) {
    CHECK_HR(Blit(direct_.to_rgb, texture, slice, direct_.rgb_view.Get()));
    CHECK_HR(Blit(direct_.to_nv12, direct_.rgb.Get(), 0, direct_.nv12_view.Get()));
    ++double_blt_frames_;
  }
  context_->CopyResource(direct_.staging.Get(), direct_.nv12.Get());
  return S_OK;
}

HRESULT Decoder::ReadNV12(const Args& args) {
  const auto time_us = Integer(args, "timeUs");
  const auto token = Integer(args, "bufferToken");
  const auto w = Integer(args, "targetWidth");
  const auto h = Integer(args, "targetHeight");
  if (time_us < 0 || time_us > INT64_MAX / 10 || token <= 0 ||
      w <= 0 || h <= 0 || w > 16384 || h > 16384 || (w | h) % 2 != 0 ||
      format_ != DXGI_FORMAT_NV12 || rotated_) {
    return E_INVALIDARG;
  }

  // token 只在当前写入期间持有编码缓冲区，取消和异常也要先释放再回复。
  uint8_t* data = nullptr;
  if (reveric_video_acquire_nv12(token, static_cast<int>(w),
                                 static_cast<int>(h), &data) != 0) {
    return E_HANDLE;
  }
  struct Lease {
    int64_t token;
    ~Lease() { reveric_video_release_nv12(token); }
  } lease{token};

  const auto start = Clock::now();
  const HRESULT setup = PrepareNV12(static_cast<UINT>(w), static_cast<UINT>(h));
  setup_ += Clock::now() - start;
  if (UnsupportedNV12(setup)) {
    direct_ = {};
    return S_FALSE;
  }
  CHECK_HR(setup);
  CHECK_HR(Select(time_us * 10));
  const auto submit_start = Clock::now();
  ComPtr<ID3D11Texture2D> texture;
  UINT slice;
  CHECK_HR(SampleTexture(current_.Get(), texture, &slice));
  const HRESULT submit = SubmitNV12(texture.Get(), slice);
  if (UnsupportedNV12(submit)) {
    direct_ = {};
    return S_FALSE;
  }
  CHECK_HR(submit);
  const auto map_start = Clock::now();
  submit_ += map_start - submit_start;

  // 同一设备上的 Map 会等复制完成，无需跨设备 EVENT 或 Flutter 采样围栏。
  D3D11_MAPPED_SUBRESOURCE mapped{};
  CHECK_HR(context_->Map(direct_.staging.Get(), 0, D3D11_MAP_READ, 0, &mapped));
  const auto copy_start = Clock::now();
  nv12_map_ += copy_start - map_start;
  const auto* src = static_cast<const uint8_t*>(mapped.pData);
  const size_t bytes = direct_.width;
  const size_t rows = direct_.height + direct_.height / 2;
  // staging 为目标可见尺寸，UV 平面紧跟 Y 的全部 RowPitch 行。
  if (!src || mapped.RowPitch < bytes) {
    context_->Unmap(direct_.staging.Get(), 0);
    return E_UNEXPECTED;
  }
  if (mapped.RowPitch == bytes) {
    std::memcpy(data, src, rows * bytes);
  } else {
    for (size_t row = 0; row < rows; ++row) {
      std::memcpy(data + row * bytes, src + row * mapped.RowPitch, bytes);
    }
  }
  context_->Unmap(direct_.staging.Get(), 0);
  nv12_copy_ += Clock::now() - copy_start;
  ++frames_;
  ++nv12_frames_;
  if (direct_.width != width_ || direct_.height != height_) {
    ++scaled_frames_;
  }
  return S_OK;
}

struct Request {
  std::string method;
  Args args;
  Reply reply;
};
}  // namespace

struct ComposeTextures::State {
  explicit State(flutter::FlutterEngine* engine)
      : channel(engine->messenger(), "reveric/compose_textures",
                &flutter::StandardMethodCodec::GetInstance()),
        registrar(FlutterDesktopRegistrarGetTextureRegistrar(
            engine->GetRegistrarForPlugin("ComposeTextures"))) {
    engine->GetGraphicsAdapter(&adapter);
    channel.SetMethodCallHandler(
        [this](const flutter::MethodCall<Value>& call, Reply reply) {
          const auto& method = call.method_name();
          if (method != "open" && method != "read" && method != "readNV12" &&
              method != "close") {
            reply->NotImplemented();
            return;
          }
          const Args* args = call.arguments()
                                 ? std::get_if<Args>(call.arguments())
                                 : nullptr;
          if (!args) {
            Fail(reply, method, E_INVALIDARG);
            return;
          }
          std::unique_lock<std::mutex> lock(mutex);
          Worker* worker = nullptr;
          if (method == "open") {
            worker = &workers[next_worker++ % 2];
          } else {
            auto it = owners.find(Integer(*args, "id"));
            if (it == owners.end()) {
              lock.unlock();
              if (method == "close") {
                reply->Success();
              } else {
                Fail(reply, method, E_HANDLE);
              }
              return;
            }
            worker = it->second;
            if (method == "close") owners.erase(it);
          }
          worker->queue.push_back({method, *args, std::move(reply)});
          if (!worker->thread.joinable()) {
            worker->thread = std::thread([this, worker] { Run(worker); });
          }
          worker->wake.notify_one();
        });
  }

  ~State() {
    channel.SetMethodCallHandler(nullptr);
    {
      std::lock_guard<std::mutex> lock(mutex);
      stop = true;
    }
    for (auto& worker : workers) {
      worker.wake.notify_one();
      if (worker.thread.joinable()) worker.thread.join();
    }
  }

  // 当前镜头和下一个镜头可以并行解码，各源的 seek、读取和销毁严格串行。
  struct Worker {
    std::deque<Request> queue;
    std::condition_variable wake;
    std::thread thread;
  };

  void Run(Worker* worker) {
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    {
      MediaFoundation mf;
      std::map<int64_t, std::unique_ptr<Decoder>> decoders;
      for (;;) {
        std::unique_lock<std::mutex> lock(mutex);
        worker->wake.wait(lock, [&] { return stop || !worker->queue.empty(); });
        if (stop) break;
        Request request = std::move(worker->queue.front());
        worker->queue.pop_front();
        lock.unlock();
        const auto& method = request.method;
        const auto& args = request.args;
        const auto& reply = request.reply;
        if (method == "open") {
          auto decoder = std::make_unique<Decoder>(registrar);
          const HRESULT hr = FAILED(com) ? com : decoder->Open(mf, adapter.Get(), args);
          if (FAILED(hr)) {
            Fail(reply, method, hr);
            continue;
          }
          // 共享槽在首次 read 时创建，尺寸改变也会更换纹理 ID。
          // 独立的会话 ID 保持请求路由稳定。
          int64_t id;
          {
            std::lock_guard<std::mutex> guard(mutex);
            id = next_session++;
            owners.emplace(id, worker);
          }
          decoders.emplace(id, std::move(decoder));
          reply->Success(Value(id));
          continue;
        }
        const auto id = Integer(args, "id");
        auto it = decoders.find(id);
        if (method == "close") {
          Value timings;
          if (it != decoders.end() && Argument<bool>(args, "timings")) {
            timings = it->second->Timings();
          }
          decoders.erase(id);
          reply->Success(timings);
          continue;
        }
        if (it == decoders.end()) {
          Fail(reply, method, E_HANDLE);
          continue;
        }
        const bool direct = method == "readNV12";
        const HRESULT hr = direct ? it->second->ReadNV12(args)
                                  : it->second->Read(args);
        if (FAILED(hr)) {
          Fail(reply, method, hr);
        } else if (direct) {
          reply->Success(Value(hr == S_OK));
        } else {
          reply->Success(Value(it->second->texture_id()));
        }
      }
    }
    if (SUCCEEDED(com)) CoUninitialize();
  }

  flutter::MethodChannel<Value> channel;
  Registrar registrar;
  ComPtr<IDXGIAdapter> adapter;
  std::mutex mutex;
  Worker workers[2];
  size_t next_worker = 0;
  int64_t next_session = 1;
  std::map<int64_t, Worker*> owners;
  bool stop = false;
};

ComposeTextures::ComposeTextures(flutter::FlutterEngine* engine)
    : state_(std::make_unique<State>(engine)) {}

ComposeTextures::~ComposeTextures() = default;
