// 职责: 为启动加载与社区弹窗共享群列表，并按需读取微信二维码。
// 关联文件:
//   lib/main.dart
//   lib/shared/services/community_group_service.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/widgets/community_group_dialog.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/io_client.dart';

import '../app_config.dart';
import '../services/community_group_service.dart';
import '../services/proxy_client.dart';
import 'settings_providers.dart';

final communityGroupServiceProvider = Provider<CommunityGroupService>((ref) {
  return CommunityGroupService(
    endpoint: Uri.parse(communityGroupsUrl),
    createClient: () async {
      final settings = await ref.read(appSettingsProvider.future);
      if (!ref.mounted) {
        throw StateError('Community group service disposed');
      }
      return IOClient(await createProxyHttpClient(settings.networkProxy));
    },
  );
});

final communityGroupsProvider = FutureProvider<List<CommunityGroup>>(
  (ref) => ref.watch(communityGroupServiceProvider).loadGroups(),
  retry: (_, _) => null,
);

final communityQrImageProvider = FutureProvider.autoDispose
    .family<Uint8List, Uri>(
      (ref, url) => ref.watch(communityGroupServiceProvider).loadQrImage(url),
      retry: (_, _) => null,
    );

/// 弹窗保持打开时也在到期瞬间撤下二维码，关闭后释放计时器。
final communityInviteExpiredProvider = Provider.autoDispose
    .family<bool, DateTime>((ref, expiresAt) {
      final remaining = expiresAt.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        return true;
      }
      final timer = Timer(remaining, ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      return false;
    });
