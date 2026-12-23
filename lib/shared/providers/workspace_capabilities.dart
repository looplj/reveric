// 职责: 按来源提供界面和命令共用的能力声明，分开表示不支持和暂时断线。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/novel_providers.dart
//   lib/desktop/widgets/home/library_home_panel.dart
//   lib/mobile/pages/library_page.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_ref.dart';
import 'remote_access_providers.dart';

final class WorkspaceCapabilities {
  const WorkspaceCapabilities({
    this.online = true,
    this.canOpen = false,
    this.canCreate = false,
    this.canEdit = false,
    this.canImport = false,
    this.canExport = false,
    this.canReadModels = false,
    this.canSelectModel = false,
  });

  static const local = WorkspaceCapabilities(
    canOpen: true,
    canCreate: true,
    canEdit: true,
    canImport: true,
    canExport: true,
    canReadModels: true,
    canSelectModel: true,
  );

  final bool online;
  final bool canOpen, canCreate;
  final bool canEdit, canImport, canExport;
  final bool canReadModels, canSelectModel;
}

final workspaceCapabilitiesProvider = Provider.autoDispose
    .family<WorkspaceCapabilities, SourceRef>((ref, source) {
      if (source == localSource) {
        return WorkspaceCapabilities.local;
      }
      final paired = ref.watch(
        remoteAccessProvider.select(
          (state) => state.clients.containsKey(source.sourceId),
        ),
      );
      if (!paired) {
        return const WorkspaceCapabilities();
      }
      return WorkspaceCapabilities(
        online: ref.watch(remoteOnlineProvider(source)),
        canOpen: true,
        canCreate: true,
        canReadModels: true,
        canSelectModel: true,
      );
    });

/// 打开和新建空作品分别授权，编辑、文件操作仍由本机书架提供。
final shelfCapabilitiesProvider = Provider.autoDispose
    .family<WorkspaceCapabilities, SourceRef>((ref, source) {
      final capabilities = ref.watch(workspaceCapabilitiesProvider(source));
      return source == localSource
          ? capabilities
          : WorkspaceCapabilities(
              online: capabilities.online,
              canOpen: capabilities.canOpen,
              canCreate: capabilities.canCreate,
            );
    });

/// 本机来源无额外设备名，远端来源返回已配对设备名称。
final sourceDisplayNameProvider = Provider.autoDispose
    .family<String?, SourceRef>((ref, source) {
      if (source == localSource) {
        return null;
      }
      return ref.watch(
        remoteAccessProvider.select((s) => s.peers[source.sourceId]?.name),
      );
    });
