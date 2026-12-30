#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

class ComposeTextures;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<ComposeTextures> compose_textures_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      system_fonts_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      process_exit_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      update_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_position_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      crash_reporting_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> director_storage_channel_;
  bool system_exit_requested_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
