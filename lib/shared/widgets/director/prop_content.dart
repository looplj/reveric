// 职责: 为视口加载道具模板，允许用户按内容摘要找回缺失的本机 GLB。
// 关联文件:
//   lib/shared/widgets/director/viewport.dart
//   lib/shared/services/director/session.dart
//   lib/shared/services/director/prop_models.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/error-handling.md
//   .agents/rules/file-access.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_scene/scene.dart' show Node;
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_placeholder.dart';
import '../../models/director/document.dart';
import '../../services/director/prop_library.dart';
import '../../services/director/background_image.dart';
import '../../services/director/prop_models.dart';
import '../../services/director/session.dart';
import '../../theme/theme.dart';
import 'strings.dart';

class DirectorPropContent extends HookWidget {
  const DirectorPropContent({
    super.key,
    required this.session,
    required this.preview,
    required this.builder,
    this.load = PropModels.load,
    this.restore = DirectorPropLibrary.pickAndRestore,
  });

  final DirectorSession session;
  final bool preview;
  final Widget Function(Map<String, Node>) builder;
  final Future<Map<String, Node>> Function(DirectorDocument) load;
  final Future<LocalProp?> Function(String) restore;

  @override
  Widget build(BuildContext context) {
    useListenable(session.history);
    final revision = useValueListenable(session.localPropsRevision);
    final images = useValueListenable(BackgroundImageOrchestrator.revision);
    final document = session.history.document;
    final objects = useMemoized(() => document.objects, [document]);
    final paths = objects
        .where((o) => o['kind'] == 'prop')
        // 同一模型可被多个对象引用，尺寸错误必须随实例变更重新定位。
        .map((o) => (PropMaterials.key(o), o['local_size_m'], o['id']))
        .join('|');
    final imageRevision =
        objects.any(
          (o) =>
              o['material']?['base_color_map'] != null ||
              o['material']?['normal_map'] != null,
        )
        ? images
        : 0;
    final cached = useMemoized(
      () => identical(load, PropModels.load)
          ? PropModels.tryCached(document)
          : null,
      [session, paths, revision, imageRevision, load],
    );
    final future = useMemoized(
      () => paths.isEmpty || cached != null ? null : load(document),
      [session, paths, revision, imageRevision, load, cached],
    );
    final loaded = useFuture(future, preserveState: false);
    if (cached != null) {
      return builder(cached);
    }
    if (future != null && loaded.connectionState != ConnectionState.done) {
      return Center(child: Text(tr(context, 'loading')));
    }
    if (loaded.error case LocalPropUnavailable error) {
      final object = objects.firstWhere(
        (o) =>
            o['geometry_key'] == error.geometry &&
            (error.objectId == null || o['id'] == error.objectId),
      );
      final message = trArgs(
        context,
        error.sizeMismatch ? 'local_prop_size' : 'local_prop_unavailable',
        {'name': object['name'] as String},
      );
      // 悬浮预览不接收点击，只在主视口提供恢复操作。
      if (preview) {
        return Center(
          child: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
        );
      }
      return Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(
            vertical: RevericSizes.directorDockHeight + RevericSpacing.lg,
          ),
          child: RevericPlaceholder.error(
            title: message,
            compact: true,
            action: error.sizeMismatch
                ? null
                : _RestoreActions(
                    key: ValueKey((session, error.geometry)),
                    geometry: error.geometry,
                    restore: restore,
                    onRefresh: () => session.localPropsRevision.value++,
                  ),
          ),
        ),
      );
    }
    if (loaded.error case PropTextureUnavailable error) {
      final object = objects.firstWhere((o) => o['id'] == error.objectId);
      return Center(
        child: Text(
          trArgs(context, 'material_unavailable', {
            'name': object['name'] as String,
          }),
        ),
      );
    }
    if (loaded.hasError) {
      return Center(child: Text(tr(context, 'operation_failed')));
    }
    return builder(loaded.data ?? const {});
  }
}

class _RestoreActions extends HookWidget {
  const _RestoreActions({
    super.key,
    required this.geometry,
    required this.restore,
    required this.onRefresh,
  });

  final String geometry;
  final Future<LocalProp?> Function(String) restore;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final busy = useState(false);
    final failure = useState<String?>(null);

    Future<void> recover() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      failure.value = null;
      try {
        final prop = await restore(geometry);
        if (context.mounted && prop != null) {
          onRefresh();
        }
      } catch (error) {
        // 服务层在发布前核对内容摘要并记录阶段错误。
        if (context.mounted) {
          failure.value = switch (error) {
            LocalPropMismatch() => 'local_prop_mismatch',
            FormatException() => 'props_invalid',
            _ => 'props_import_error',
          };
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: RevericSpacing.xs,
          children: [
            RevericButton.primary(
              key: const ValueKey('director-restore-local-prop'),
              label: tr(context, 'local_prop_restore'),
              loading: busy.value,
              onPressed: busy.value ? null : recover,
            ),
            RevericButton.text(
              label: tr(context, 'retry'),
              onPressed: busy.value ? null : onRefresh,
            ),
          ],
        ),
        if (failure.value case final label?)
          Text(
            tr(context, label),
            textAlign: TextAlign.center,
            style: RevericTheme.typographyOf(
              context,
            ).uiSmall.copyWith(color: RevericTheme.colorsOf(context).error),
          ),
      ],
    );
  }
}
