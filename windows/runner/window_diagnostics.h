#ifndef RUNNER_WINDOW_DIAGNOSTICS_H_
#define RUNNER_WINDOW_DIAGNOSTICS_H_

#include <windows.h>

// 仅观察 wWinMain 的外层消息循环，不发探测消息，不改变取消息的顺序。
namespace window_diagnostics {
void Start(HWND window);
void BeginDispatch(const MSG& message);
void EndDispatch();
void Stop();
}  // namespace window_diagnostics

#endif  // RUNNER_WINDOW_DIAGNOSTICS_H_
