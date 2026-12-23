// 职责: 为只读内容订阅选取目标设备，传给电脑的参数只包含业务身份。
// 关联文件:
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/services/remote_access/reading.dart
//   lib/shared/services/remote_access/works.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_ref.dart';
import '../services/remote_access/reading.dart';
import '../services/remote_access/rpc.dart';
import 'remote_access_providers.dart';

export '../services/remote_access/reading.dart';

Stream<T> watchRemoteReading<T>(
  Ref ref,
  WorkRef work,
  RemoteMethod<T> method, [
  Params args = const {},
]) => ref.watch(remoteClientProvider(work.source)).watch(method, {
  'workId': work.workId,
  ...args,
});

final remoteSceneDetailsProvider = FutureProvider.autoDispose
    .family<SceneDetails?, SceneRef>((ref, target) {
      final client = ref.watch(remoteClientProvider(target.work.source));
      return client.call(remoteSceneDetails, {
        'workId': target.work.workId,
        'sceneId': target.sceneId,
      });
    });
