// 职责: 为双端场次入口加载同一编辑会话并展示场次属性表单。
// 关联文件:
//   lib/shared/widgets/screenplay/scene_properties_form.dart
//   lib/shared/widgets/screenplay/document_session.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/screenplay_document.dart';
import '../../models/work_ref.dart';
import '../../providers/screenplay_providers.dart';
import '../../theme/theme.dart';
import 'document_session.dart';
import 'scene_properties_form.dart';

Future<void> showSceneProperties(
  BuildContext context, {
  required String databasePath,
  required String novelId,
  required String sceneId,
  required String episodeId,
  bool mobile = false,
  ScreenplayDocumentSession? session,
}) {
  final content = ScreenplaySceneProperties(
    novelId: novelId,
    databasePath: databasePath,
    sceneId: sceneId,
    episodeId: episodeId,
    session: session,
  );
  if (mobile) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .78,
      ),
      builder: (_) => content,
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(child: SizedBox(width: 640, child: content)),
  );
}

class ScreenplaySceneProperties extends HookConsumerWidget {
  const ScreenplaySceneProperties({
    super.key,
    required this.databasePath,
    required this.novelId,
    required this.sceneId,
    required this.episodeId,
    this.session,
  });
  final String databasePath;
  final String novelId;
  final String sceneId;
  final String episodeId;
  final ScreenplayDocumentSession? session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final episode = (work: localWorkRef(novelId), episodeId: episodeId);
    final container = ProviderScope.containerOf(context, listen: false);
    final future = useMemoized(() async {
      if (session != null) {
        if (session!.episode != episode) {
          throw StateError('screenplay.episode_mismatch');
        }
        return session!.controller.screenplay!;
      }
      final queries = await container.read(
        screenplaySceneQueriesProvider(episode.work).future,
      );
      return queries.readDocument(episode, sceneIds: {sceneId});
    }, [container, episode, sceneId, session]);
    final snapshot = useFuture(future, preserveState: false);
    final document = snapshot.data;
    if (document == null || !document.scenes.containsKey(sceneId)) {
      return Padding(
        padding: const EdgeInsets.all(RevericSpacing.x2l),
        child: snapshot.hasError || document != null
            ? Text(context.t(LocaleKeys.screenplaySaveFailed))
            : const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              ),
      );
    }
    return _LoadedProperties(
      key: ValueKey((episode, sceneId)),
      episode: episode,
      databasePath: databasePath,
      sceneId: sceneId,
      document: document,
      session: session,
    );
  }
}

class _LoadedProperties extends HookConsumerWidget {
  const _LoadedProperties({
    required this.databasePath,
    super.key,
    required this.episode,
    required this.sceneId,
    required this.document,
    this.session,
  });
  final String databasePath;
  final EpisodeRef episode;
  final String sceneId;
  final ScreenplayDocument document;
  final ScreenplayDocumentSession? session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final container = ProviderScope.containerOf(context, listen: false);
    final editing = useMemoized(
      () =>
          session ??
          ScreenplayDocumentSession.forEpisode(container, episode, document),
      [session, container, episode, sceneId],
    );
    useEffect(() => session == null ? editing.dispose : null, [
      editing,
      session,
    ]);
    return ScenePropertiesForm(
      databasePath: databasePath,
      sceneId: sceneId,
      session: editing,
    );
  }
}
