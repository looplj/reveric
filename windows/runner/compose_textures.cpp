// 职责: 用 Media Foundation 按展示时间取帧，在 D3D11 转色后向 Flutter 发布共享纹理。
// 关联文件:
//   windows/runner/compose_textures.h
//   lib/shared/services/compose/texture_source.dart
//   lib/shared/services/compose/frame_decoder.dart

#include "compose_textures.h"

#include <d3d10_1.h>
#include <d3d11.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_texture_registrar.h>

#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <thread>

#include "utils.h"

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

// 普通播放器继续由 FVP 驱动。剪辑只需要确定的 PTS 和一张可快照的图像，
// 保留 Flutter 的 GPU 快照和 Compose 绘制，避免每帧在 CPU 上搬运 BGRA。
// Dart 在快照采样完成后才请求下一帧，因此同一源可以复用共享句柄。
struct Surface {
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

class Decoder {
 public:
  explicit Decoder(Registrar registrar) : registrar_(registrar) {}
  ~Decoder() {
    // Flutter 可能仍在 raster 线程打开句柄，等待异步注销再释放它。
    if (id_ >= 0) {
      FlutterDesktopTextureRegistrarUnregisterExternalTexture(
          registrar_, id_, [](void* data) { delete static_cast<Surface*>(data); },
          surface_.release());
    }
  }

  int64_t id() const { return id_; }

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
    vfr_ = Argument<bool>(args, "vfr");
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
    CHECK_HR(CreateOutput(args));
    id_ = surface_->Register(registrar_);
    return id_ < 0 ? DXGI_ERROR_UNSUPPORTED : S_OK;
  }

  HRESULT Read(int64_t time_us) {
    if (time_us < 0 || time_us > INT64_MAX / 10) return E_INVALIDARG;
    const int64_t target = time_us * 10;
    if (target == last_request_) return S_OK;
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
      PROPVARIANT position{};
      position.vt = VT_I8;
      // SetCurrentPosition 接收剪辑时间。把样本偏移也加进来会让末帧越界。
      position.hVal.QuadPart = target;
      CHECK_HR(reader_->SetCurrentPosition(GUID_NULL, position));
      current_pts_ = -1;
      ended_ = false;
    }
    // VFR 使用下一帧的 PTS 划分展示区间，保留该样本供后续请求消费。
    // CFR 容忍封装时基的量化误差，不能把跳过目标的下一帧写入缓存。
    ComPtr<IMFSample> selected;
    while (!ended_ || pending_) {
      CHECK_HR(NextSample(deadline));
      if (!pending_) break;
      if (vfr_ && pending_pts_ > target + 5) break;
      if (!vfr_ && pending_pts_ - target > frame_ticks_ / 3) {
        return MF_E_INVALID_TIMESTAMP;
      }
      if (vfr_ || target - pending_pts_ <= frame_ticks_ / 3) {
        selected = std::move(pending_);
        current_pts_ = pending_pts_;
        if (!vfr_ || current_pts_ >= target) break;
      } else {
        pending_.Reset();
      }
    }
    if (selected) {
      CHECK_HR(Publish(selected.Get()));
    } else if (!vfr_ || current_pts_ < 0) {
      return MF_E_INVALID_TIMESTAMP;
    }
    last_request_ = target;
    return S_OK;
  }

 private:
  HRESULT NextSample(ULONGLONG deadline) {
    while (!pending_ && !ended_) {
      if (GetTickCount64() >= deadline) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
      DWORD flags = 0;
      CHECK_HR(reader_->ReadSample(kVideo, 0, nullptr, &flags, &pending_pts_,
                                   &pending_));
      if (flags & MF_SOURCE_READERF_ERROR) return E_FAIL;
      ended_ = (flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0;
      pending_pts_ -= origin_;
    }
    return S_OK;
  }

  HRESULT CreateOutput(const Args& args);
  HRESULT Publish(IMFSample* sample);

  static constexpr DWORD kVideo =
      static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  Registrar registrar_;
  int64_t id_ = -1;
  UINT width_ = 0, height_ = 0;
  DXGI_FORMAT format_ = DXGI_FORMAT_UNKNOWN;
  bool vfr_ = false, ended_ = false;
  int64_t frame_ticks_ = 0, last_request_ = -1, current_pts_ = -1;
  LONGLONG origin_ = 0, pending_pts_ = 0;
  std::unique_ptr<Surface> surface_ = std::make_unique<Surface>();
  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11DeviceContext> context_;
  ComPtr<ID3D11VideoDevice> video_;
  ComPtr<ID3D11VideoContext> processor_context_;
  ComPtr<ID3D11VideoProcessorEnumerator> formats_;
  ComPtr<ID3D11VideoProcessor> processor_;
  ComPtr<ID3D11VideoProcessorOutputView> output_;
  ComPtr<ID3D11Texture2D> sync_pixel_;
  ComPtr<ID3D11Query> ready_;
  ComPtr<IMFDXGIDeviceManager> manager_;
  ComPtr<IMFSourceReader> reader_;
  ComPtr<IMFSample> pending_;
};

HRESULT Decoder::CreateOutput(const Args& args) {
  D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc{};
  desc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  desc.InputWidth = desc.OutputWidth = width_;
  desc.InputHeight = desc.OutputHeight = height_;
  desc.InputFrameRate = desc.OutputFrameRate = {
      10000000, static_cast<UINT>(frame_ticks_)};
  desc.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
  CHECK_HR(video_->CreateVideoProcessorEnumerator(&desc, &formats_));
  constexpr auto bgra = DXGI_FORMAT_B8G8R8A8_UNORM;
  UINT input_flags = 0, output_flags = 0;
  CHECK_HR(formats_->CheckVideoProcessorFormat(format_, &input_flags));
  CHECK_HR(formats_->CheckVideoProcessorFormat(bgra, &output_flags));
  if (!(input_flags & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_INPUT) ||
      !(output_flags & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_OUTPUT)) {
    return DXGI_ERROR_UNSUPPORTED;
  }
  CHECK_HR(video_->CreateVideoProcessor(formats_.Get(), 0, &processor_));
  auto* processor = processor_.Get();
  processor_context_->VideoProcessorSetStreamAutoProcessingMode(
      processor, 0, FALSE);
  processor_context_->VideoProcessorSetStreamFrameFormat(
      processor, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  const RECT crop{0, 0, static_cast<LONG>(width_), static_cast<LONG>(height_)};
  processor_context_->VideoProcessorSetStreamSourceRect(processor, 0, TRUE, &crop);
  processor_context_->VideoProcessorSetStreamDestRect(processor, 0, TRUE, &crop);
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE input{};
  input.YCbCr_Matrix = Argument<bool>(args, "bt709") ? 1 : 0;
  input.Nominal_Range = Argument<bool>(args, "fullRange")
                            ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255
                            : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
  processor_context_->VideoProcessorSetStreamColorSpace(processor, 0, &input);
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE output{};
  output.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
  processor_context_->VideoProcessorSetOutputColorSpace(processor, &output);
  processor_context_->VideoProcessorSetOutputAlphaFillMode(
      processor, D3D11_VIDEO_PROCESSOR_ALPHA_FILL_MODE_OPAQUE, 0);

  D3D11_TEXTURE2D_DESC texture{};
  texture.Width = width_;
  texture.Height = height_;
  texture.MipLevels = texture.ArraySize = texture.SampleDesc.Count = 1;
  texture.Format = bgra;
  texture.Usage = D3D11_USAGE_DEFAULT;
  texture.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  texture.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
  CHECK_HR(device_->CreateTexture2D(&texture, nullptr, &surface_->texture));
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC view{};
  view.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  CHECK_HR(video_->CreateVideoProcessorOutputView(
      surface_->texture.Get(), formats_.Get(), &view, &output_));
  ComPtr<IDXGIResource> resource;
  CHECK_HR(surface_->texture.As(&resource));
  auto& info = surface_->info;
  info.struct_size = sizeof(info);
  info.width = info.visible_width = width_;
  info.height = info.visible_height = height_;
  info.format = kFlutterDesktopPixelFormatBGRA8888;
  CHECK_HR(resource->GetSharedHandle(&info.handle));
  texture.Width = texture.Height = 1;
  texture.BindFlags = texture.MiscFlags = 0;
  CHECK_HR(device_->CreateTexture2D(&texture, nullptr, &sync_pixel_));
  const D3D11_QUERY_DESC event{D3D11_QUERY_EVENT, 0};
  return device_->CreateQuery(&event, &ready_);
}

HRESULT Decoder::Publish(IMFSample* sample) {
  ComPtr<IMFMediaBuffer> buffer;
  CHECK_HR(sample->GetBufferByIndex(0, &buffer));
  ComPtr<IMFDXGIBuffer> gpu;
  CHECK_HR(buffer.As(&gpu));
  ComPtr<ID3D11Texture2D> texture;
  CHECK_HR(gpu->GetResource(IID_PPV_ARGS(&texture)));
  D3D11_TEXTURE2D_DESC desc{};
  texture->GetDesc(&desc);
  // DXVA 解码面可向上对齐。只采样可见区域，拒绝解码器改变格式后的旧配置。
  if (desc.Format != format_ || desc.Width < width_ || desc.Height < height_ ||
      desc.MipLevels != 1) {
    return MF_E_UNSUPPORTED_D3D_TYPE;
  }
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC view{};
  view.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  CHECK_HR(gpu->GetSubresourceIndex(&view.Texture2D.ArraySlice));
  ComPtr<ID3D11VideoProcessorInputView> input;
  CHECK_HR(video_->CreateVideoProcessorInputView(
      texture.Get(), formats_.Get(), &view, &input));
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.pInputSurface = input.Get();
  CHECK_HR(processor_context_->VideoProcessorBlt(
      processor_.Get(), output_.Get(), 0, 1, &stream));

  // Flutter/ANGLE 在另一个设备上读取共享纹理。Intel Iris Xe 和 MX330
  // 实测只在 VideoProcessorBlt 后查询 EVENT 仍可能读到旧帧。用一次
  // GPU 内的单像素复制让查询依赖转色结果，无需回读 CPU 或复制整帧。
  const D3D11_BOX pixel{0, 0, 0, 1, 1, 1};
  context_->CopySubresourceRegion(sync_pixel_.Get(), 0, 0, 0, 0,
                                  surface_->texture.Get(), 0, &pixel);
  context_->End(ready_.Get());
  context_->Flush();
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
  CHECK_HR(result);
  return FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
             registrar_, id_) ? S_OK : E_FAIL;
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
          if (method != "open" && method != "read" && method != "close") {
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
          const auto id = decoder->id();
          decoders.emplace(id, std::move(decoder));
          {
            std::lock_guard<std::mutex> guard(mutex);
            owners.emplace(id, worker);
          }
          reply->Success(Value(id));
          continue;
        }
        const auto id = Integer(args, "id");
        if (method == "close") {
          decoders.erase(id);
          reply->Success();
          continue;
        }
        auto it = decoders.find(id);
        const HRESULT hr = it == decoders.end()
                               ? E_HANDLE
                               : it->second->Read(Integer(args, "timeUs"));
        if (FAILED(hr)) {
          Fail(reply, method, hr);
        } else {
          reply->Success();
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
  std::map<int64_t, Worker*> owners;
  bool stop = false;
};

ComposeTextures::ComposeTextures(flutter::FlutterEngine* engine)
    : state_(std::make_unique<State>(engine)) {}

ComposeTextures::~ComposeTextures() = default;
