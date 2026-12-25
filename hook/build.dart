// 职责: 用当前 Flutter 引擎的 impellerc 编译合成器使用的 GPU 着色器。
// 关联文件:
//   shaders/compose/compose.shaderbundle.json
//   pubspec.yaml

import 'package:flutter_gpu_shaders/build.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    await buildShaderBundleJson(
      buildInput: input,
      buildOutput: output,
      manifestFileName: 'shaders/compose/compose.shaderbundle.json',
    );
  });
}
