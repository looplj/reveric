// 职责: 将已配对设备的请求交给当前桌面实例的本机业务实现。
// 关联文件:
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/session.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'previews.dart';
import 'production.dart';
import 'rpc.dart';
import 'session.dart';
import 'works.dart';

void registerRemoteRoutes(RemoteRouter router, ProviderContainer container) {
  registerWorkRoutes(router, container);
  registerSessionRoutes(router, container);
  registerProductionRoutes(router, container);
  registerPreviewRoutes(router, container);
}
