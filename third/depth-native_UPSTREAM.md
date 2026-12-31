# 深度原生模块来源

`depth-native/` 是 Reveric 维护的独立 C++ 任务进程及构建、验证工具，不是 Flutter 插件，
也不是未经修改的上游源码镜像。应用通过进程协议调用它。

## Video Depth Anything

- 上游：https://github.com/DepthAnything/Video-Depth-Anything
- 钉选 commit：`4f5ae23172ba60fd7bc11ef671cca678842c7072`
- 来源模型：`depth-anything/Video-Depth-Anything-Small`
- Small 权重 SHA-256：`13379300b739e659f076a59d52e9801bd8d38c541a7e71f73bbca4dcfb013609`
- 许可证：Apache-2.0，保留在 `depth-native/LICENSE.vda`。

本地实现将窗口选择、关键帧对齐和接缝混合算法移植到 C++，以分窗口文件读写限制内存增长，
增加全片灰度映射、JSONL 进度和宿主退出检测。模型转换与发布由独立的
`video-depth-anything-small-onnx` 仓库维护，此处不保留模型导出或发布脚本。

## ONNX Runtime

- 上游：https://github.com/microsoft/onnxruntime
- 版本：1.31.0
- commit：`402979ac1bef89dcd55add41eaa7277c407599eb`
- 许可证：MIT；构建时从官方 SDK 复制 `LICENSE` 和 `ThirdPartyNotices.txt`，随应用分发。

macOS ARM64 使用算子清单、CPU 后端与 LTO 自行构建，最低部署目标为 macOS 12。
Windows x64 从准备脚本指定的源码构建裁剪库，构建前校验源码树。
构建目录为 `build/depth-native/`。SDK 另存一份到 Git 忽略的 `third/depth-native/Binaries/`，机器缓存和校验规则见[构建说明](depth-native/README.md#构建)。

升级模型或运行库时，重新核对 `required_operators.config`，覆盖优化器生成的融合算子，
运行原生测试、数值比较和桌面媒体集成测试，再检查各平台打包与动态库加载。
Windows 与 macOS 12 实机验收不由本机 ARM64 构建结果替代。

## SAM 2.1 Tiny

- 本地追踪入口为 `depth-native/tracking.cpp`。视频追踪按点或框逐帧产生蒙版，使用同一个桌面 CPU 运行库和独立进程。
- 上游 [Meta SAM 2](https://github.com/facebookresearch/sam2)，[Diffusion Studio 512×512 FP16 ONNX 模型](https://huggingface.co/diffusionstudio/sam2.1-tiny-video-onnx-fp16/tree/66673b5db39371b7dd7847f4d3bc0d4f4179b79e)，Apache-2.0。模型由客户端按需下载，不打包进应用。五张图和常数文件各自的散列、字节数在 [模型清单](../lib/shared/services/tracking/models.dart)。
- 更新时使用 ORT 1.31.0 的 CPU 执行器、ORT_ENABLE_BASIC 级别，合并五份原始图和优化后图的算子到 `required_operators.config`，保留深度估计所需算子。更改清单将刷新两平台裁剪库缓存。
