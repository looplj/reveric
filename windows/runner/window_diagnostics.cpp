#include "window_diagnostics.h"

#include <atomic>
#include <cstdio>
#include <cstring>
#include <filesystem>

#include "crash_handler.h"

namespace window_diagnostics {
namespace {

constexpr DWORD kSampleMs = 500;
constexpr DWORD kSlowMs = 1000;
constexpr DWORD kSummaryMs = 15000;
constexpr DWORD kMaxLogBytes = 2 * 1024 * 1024;

HANDLE stop_event = nullptr;
HANDLE worker = nullptr;
HWND main_window = nullptr;
HWND flutter_runner = nullptr;

enum class Kind : DWORD { idle, flutter, input, paint, size, other };
struct Dispatch {
  DWORD ms;
  Kind kind;
};
static_assert(std::atomic<Dispatch>::is_always_lock_free);
std::atomic<Dispatch> current(Dispatch{}), longest(Dispatch{});
std::atomic<DWORD> completed{0}, flutter_wakes{0}, inputs{0};
std::atomic<DWORD> max_input_wait{0};

DWORD Tick() {
  // MSG.time 只有低 32 位，按无符号差值处理回绕。
  return static_cast<DWORD>(GetTickCount64());
}

Kind Classify(const MSG& msg) {
  if (msg.message == WM_NULL && msg.hwnd) {
    // 引擎把唤醒投递到专用消息窗口。只缓存本线程收到的目标，不记录窗口标题。
    if (!flutter_runner) {
      wchar_t name[64] = {};
      if (GetClassNameW(msg.hwnd, name, 64) &&
          wcscmp(name, L"FlutterTaskRunnerWindow") == 0) {
        flutter_runner = msg.hwnd;
      }
    }
    if (msg.hwnd == flutter_runner) {
      return Kind::flutter;
    }
  }
  switch (msg.message) {
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_MBUTTONDOWN:
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL:
      if (msg.hwnd == main_window || IsChild(main_window, msg.hwnd)) {
        return Kind::input;
      }
      break;
    case WM_PAINT:
      return Kind::paint;
    case WM_SIZE:
      return Kind::size;
  }
  return Kind::other;
}

void ReportError(const char* stage, DWORD error) {
  char message[128] = {};
  snprintf(message, sizeof(message), "WindowDiagnostics %s failed error=%lu\n",
           stage, error);
  OutputDebugStringA(message);
}

void Append(const std::wstring& path, const char* line) {
  WIN32_FILE_ATTRIBUTE_DATA info{};
  if (GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &info) &&
      (info.nFileSizeHigh || info.nFileSizeLow >= kMaxLogBytes)) {
    if (!MoveFileExW(path.c_str(), (path + L".previous").c_str(),
                     MOVEFILE_REPLACE_EXISTING)) {
      ReportError("rotate", GetLastError());
      return;
    }
  }
  HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    ReportError("open", GetLastError());
    return;
  }
  const DWORD length = static_cast<DWORD>(strlen(line));
  DWORD written = 0;
  if (!WriteFile(file, line, length, &written, nullptr)) {
    ReportError("write", GetLastError());
  } else if (written != length) {
    ReportError("short write", ERROR_WRITE_FAULT);
  }
  CloseHandle(file);
}

// IsHungAppWindow 是可选的系统诊断信号，缺失时明确记录 unknown。
using HungProbe = BOOL(WINAPI*)(HWND);
HungProbe ResolveProbe() {
  const auto address = GetProcAddress(GetModuleHandleW(L"user32.dll"),
                                      "IsHungAppWindow");
  HungProbe probe = nullptr;
  static_assert(sizeof(probe) == sizeof(address));
  memcpy(&probe, &address, sizeof(probe));
  return probe;
}

DWORD WINAPI Monitor(void*) {
  const auto directory =
      std::filesystem::path(crash_handler::GetCrashDumpDirectory()).parent_path() /
      L"logs";
  if (!CreateDirectoryW(directory.c_str(), nullptr) &&
      GetLastError() != ERROR_ALREADY_EXISTS) {
    ReportError("mkdir", GetLastError());
    return 1;
  }
  const auto path = (directory / L"window_response.log").wstring();
  const auto probe = ResolveProbe();
  const DWORD tid = GetWindowThreadProcessId(main_window, nullptr);
  int previous = -2;
  DWORD last_sample = Tick();
  DWORD last_log = last_sample;
  for (;;) {
    DWORD pid = 0;
    if (GetWindowThreadProcessId(main_window, &pid) != tid ||
        pid != GetCurrentProcessId()) {
      return 0;
    }
    const int hung = probe ? (probe(main_window) != FALSE) : -1;
    const Dispatch active = current.load();
    const DWORD now = Tick();
    const DWORD gap = now - last_sample;
    last_sample = now;
    // GetMessage 空闲等待不算卡顿。模态窗口的嵌套循环也会拉长外层分发，
    // 所以只记录耗时，绝不据此推断 Windows 已将窗口判为未响应。
    const DWORD busy = active.kind == Kind::idle ? 0 : now - active.ms;
    if (hung != previous || hung == 1 || gap >= 3 * kSampleMs ||
        busy >= kSlowMs || longest.load().ms >= kSlowMs ||
        max_input_wait.load() >= kSlowMs || now - last_log >= kSummaryMs) {
      SYSTEMTIME time{};
      GetLocalTime(&time);
      const Dispatch peak = longest.exchange({});
      const char* kinds[] = {"idle", "flutter", "input", "paint", "size", "other"};
      char line[512] = {};
      snprintf(line, sizeof(line),
          "%04d-%02d-%02d %02d:%02d:%02d.%03d pid=%lu tid=%lu hwnd=%p "
          "hung=%s visible=%d minimized=%d span_ms=%lu sample_gap_ms=%lu "
          "active=%s active_ms=%lu dispatches=%lu flutter_wakes=%lu "
          "inputs=%lu max_input_wait_ms=%lu max_dispatch_ms=%lu peak=%s\r\n",
          time.wYear, time.wMonth, time.wDay, time.wHour, time.wMinute,
          time.wSecond, time.wMilliseconds, pid, tid, static_cast<void*>(main_window),
          hung < 0 ? "unknown" : (hung ? "1" : "0"),
          IsWindowVisible(main_window) != FALSE, IsIconic(main_window) != FALSE,
          now - last_log, gap, kinds[static_cast<DWORD>(active.kind)], busy,
          completed.exchange(0), flutter_wakes.exchange(0), inputs.exchange(0),
          max_input_wait.exchange(0), peak.ms, kinds[static_cast<DWORD>(peak.kind)]);
      Append(path, line);
      last_log = now;
    }
    previous = hung;
    const DWORD result = WaitForSingleObject(stop_event, kSampleMs);
    if (result != WAIT_TIMEOUT) {
      if (result == WAIT_FAILED) {
        ReportError("wait", GetLastError());
      }
      return 0;
    }
  }
}

}  // namespace

void Start(HWND window) {
  main_window = window;
  stop_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!stop_event) {
    ReportError("create event", GetLastError());
    return;
  }
  worker = CreateThread(nullptr, 0, Monitor, nullptr, 0, nullptr);
  if (!worker) {
    ReportError("start", GetLastError());
    CloseHandle(stop_event);
  }
}

void BeginDispatch(const MSG& message) {
  const DWORD now = Tick();
  const Kind kind = Classify(message);
  current.store({now, kind});
  if (kind == Kind::input) {
    const DWORD wait = now - message.time;
    // 仅主线程写入峰值，采样线程只清零。
    if (wait <= MAXLONG && wait > max_input_wait.load()) {
      max_input_wait.store(wait);
    }
  }
}

void EndDispatch() {
  const Dispatch active = current.exchange({});
  const DWORD elapsed = Tick() - active.ms;
  if (elapsed > longest.load().ms) {
    longest.store({elapsed, active.kind});
  }
  ++completed;
  if (active.kind == Kind::input) {
    ++inputs;
  } else if (active.kind == Kind::flutter) {
    ++flutter_wakes;
  }
}

void Stop() {
  if (!worker) {
    return;
  }
  SetEvent(stop_event);
  // 退出时不无限等待日志盘。超时后由进程退出回收仍在使用的事件句柄。
  const DWORD result = WaitForSingleObject(worker, 250);
  if (result == WAIT_OBJECT_0) {
    CloseHandle(stop_event);
  } else {
    ReportError("stop", result == WAIT_FAILED ? GetLastError() : result);
  }
  CloseHandle(worker);
}

}  // namespace window_diagnostics
