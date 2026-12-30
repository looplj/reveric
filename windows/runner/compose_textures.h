// 职责: 管理 Windows 合成取帧通道与引擎的生命周期。
// 关联文件:
//   windows/runner/compose_textures.cpp
//   windows/runner/flutter_window.cpp

#ifndef RUNNER_COMPOSE_TEXTURES_H_
#define RUNNER_COMPOSE_TEXTURES_H_

#include <flutter/flutter_engine.h>

#include <memory>

class ComposeTextures {
 public:
  explicit ComposeTextures(flutter::FlutterEngine* engine);
  ~ComposeTextures();

 private:
  struct State;
  std::unique_ptr<State> state_;
};

#endif  // RUNNER_COMPOSE_TEXTURES_H_
