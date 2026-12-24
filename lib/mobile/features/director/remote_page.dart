// 职责: 按机位或切镜查看电脑渲染的导演台画面和当前帧的角色、道具位置。
// 关联文件:
//   lib/shared/providers/remote_previews.dart
//   lib/shared/models/director/sampling.dart
//   lib/mobile/features/production/remote_preview.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/components/reveric_select.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/director/document.dart';
import '../../../shared/models/director/sampling.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/providers/remote_previews.dart';
import '../../../shared/services/remote_access/media.dart';
import '../../../shared/services/remote_access/previews.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/editing/support.dart';
import '../production/remote_preview.dart';

class RemoteDirectorPage extends HookConsumerWidget {
  const RemoteDirectorPage({
    super.key,
    required this.target,
    required this.canvasId,
  });
  final StagingRef target;
  final String canvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scene = PreviewTarget(
      canvas: (work: target.work, canvasId: canvasId),
      id: target.stagingId,
    );
    final state = ref.watch(directorPreviewDocumentProvider(scene));
    final position = useState(0);
    final selection = useState<String?>(null);
    final title = state.value?.title ?? '';
    return RemotePreviewScaffold(
      title: title.isEmpty ? context.t(LocaleKeys.directorTitle) : title,
      child: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.commonLoadFailed),
          ),
        ),
        data: (snapshot) {
          final doc = snapshot.document;
          if (doc == null) {
            return Center(
              child: RevericPlaceholder.empty(
                icon: RevericIcons.video_camera,
                title: context.t(LocaleKeys.productionNoScene),
              ),
            );
          }
          final frame = position.value.clamp(0, doc.durationFrames);
          final camera = doc.camera(selection.value) == null
              ? null
              : selection.value;
          return RemoteFramePreview(
            image: RemoteImage(
              ref.watch(remoteClientProvider(target.work.source)),
              directorFrame,
              {
                ...previewArgs(scene),
                'version': snapshot.version,
                'frame': frame,
                'camera': ?camera,
              },
            ),
            frame: (current: frame, last: doc.durationFrames),
            onSeek: (next) => position.value = next,
            details: _SceneDetails(
              document: doc,
              frame: frame,
              camera: camera,
              onCamera: (id) => selection.value = id,
              onCut: (next) {
                selection.value = null;
                position.value = next;
              },
            ),
          );
        },
      ),
    );
  }
}

class _SceneDetails extends HookWidget {
  const _SceneDetails({
    required this.document,
    required this.frame,
    required this.camera,
    required this.onCamera,
    required this.onCut,
  });
  final DirectorDocument document;
  final int frame;
  final String? camera;
  final ValueChanged<String?> onCamera;
  final ValueChanged<int> onCut;

  @override
  Widget build(BuildContext context) {
    final typo = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    final cameras = document.activeCameras;
    final cuts = document.cuts;
    final active = camera ?? document.cameraAt(frame);
    final sample = useMemoized(
      () => sampleDocument(document, frame),
      [document, frame],
    );
    final currentCut = cuts.where((cut) => cut['frame'] <= frame).lastOrNull;
    String location(Json item) {
      final xyz = (item['position'] as List).cast<num>();
      return [
        for (final (i, n) in xyz.indexed) '${"XYZ"[i]} ${n.toStringAsFixed(2)}',
      ].join('   ');
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.lg,
        0,
        RevericSpacing.lg,
        RevericSpacing.lg,
      ),
      children: [
        RevericSelect<String>(
          value: camera ?? '',
          items: [
            RevericSelectItem(
              value: '',
              label: context.t(LocaleKeys.directorSequence),
            ),
            for (final c in cameras)
              RevericSelectItem(value: c['id'], label: c['name']),
          ],
          onChanged: (id) => onCamera(id.isEmpty ? null : id),
        ),
        if (sample.cameras[active] case final view?)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const RevericIcon(RevericIcons.video_camera),
            title: Text(view['name']),
            subtitle: Text(location(view), style: typo.uiSmall),
          ),
        if (cuts.isNotEmpty) ...[
          Text(
            context.t(LocaleKeys.directorCameraCuts),
            style: typo.uiSemibold,
          ),
          for (final cut in cuts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              selected: camera == null && identical(currentCut, cut),
              title: Text(
                sample.cameras[cut['camera_id']]?['name'] as String? ?? '',
              ),
              subtitle: cut['caption'] == null ? null : Text(cut['caption']),
              trailing: Text(editingTimecode(cut['frame'])),
              onTap: () => onCut(cut['frame']),
            ),
        ],
        const Divider(),
        Text(context.t(LocaleKeys.directorObjects), style: typo.uiSemibold),
        for (final object in sample.objects)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(object['name']),
            subtitle: Text(
              location(object),
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
            ),
          ),
      ],
    );
  }
}
