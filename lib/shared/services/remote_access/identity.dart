// 职责: 读取本机在远程访问中默认显示的设备名称。
// 关联文件:
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/providers/remote_access_providers.dart

import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

// Android 的 localHostname 固定为 localhost，iOS 16 起 UIDevice.name 只返回「iPhone」，
// 所以取系统设置里的设备名或机型名。
Future<String> defaultDeviceName() async {
  final info = DeviceInfoPlugin();
  if (Platform.isAndroid) {
    final android = await info.androidInfo;
    return android.name.isEmpty ? android.model : android.name;
  }
  if (Platform.isIOS) {
    return (await info.iosInfo).modelName;
  }
  if (Platform.isMacOS) {
    return (await info.macOsInfo).computerName;
  }
  if (Platform.isWindows) {
    return (await info.windowsInfo).computerName;
  }
  return Platform.localHostname;
}
