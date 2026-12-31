// 职责: 从当前作品选择子时间线，将固定或跟随版本的片段追加到主轨。
// 关联文件:
//   lib/shared/widgets/editing/assets.dart
//   lib/shared/services/editing/nesting.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'dart:async';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../services/editing/nesting.dart';
import '../../services/editing/service.dart';
import '../../services/editing/session.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import 'controller.dart';
import 'host.dart';

final _log = AppLogger.forModule('NestedTimeline');

/// 只在可写工作区提供导航。切换前等待当前工程保存，避免返回时沿用旧快照。
class NestedTimelineScope extends InheritedWidget {
  const NestedTimelineScope({
    super.key,
    required super.child,
    required this.enter,
  });
  final void Function(String id, String? episode) enter;
  static NestedTimelineScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NestedTimelineScope>();
  @override
  bool updateShouldNotify(NestedTimelineScope oldWidget) =>
      oldWidget.enter != enter;

  Future<void> open(
    BuildContext context,
    EditingSession session,
    String id,
  ) async {
    final projects = session.projects;
    if (session.readOnly ||
        projects is! EditingService ||
        session.commandBusy) {
      throw const EditingConflict();
    }
    final episode = await projects.owningEpisode(id);
    if (!context.mounted) {
      return;
    }
    await session.flush();
    if (context.mounted && !session.dirty && session.error == null) {
      enter(id, episode);
    }
  }
}

class InsertTimelineButton extends StatelessWidget {
  const InsertTimelineButton({
    super.key,
    required this.controller,
    required this.presenter,
  });

  final EditingController controller;
  final EditingPanelPresenter? presenter;

  @override
  Widget build(BuildContext context) {
    final session = controller.session;
    if (session.readOnly || session.projects is! EditingService) {
      return const SizedBox.shrink();
    }
    final locked = controller.doc.mainTrack.locked;
    final label = context.t(LocaleKeys.editingNest);
    Future<void> show() async {
      if (presenter case final sheet?) {
        await sheet(
          context,
          session,
          (_) => (title: label, body: _TimelineChoices(session, mobile: true)),
        );
        return;
      }
      await showRevericDialog<void>(
        context: context,
        builder: (_) => _TimelineChoices(session, mobile: false),
      );
    }

    return Tooltip(
      message: locked ? context.t(LocaleKeys.editingTrackLocked) : label,
      child: RevericButton.secondary(
        label: label,
        icon: RevericIcons.stack,
        size: presenter == null
            ? RevericButtonSize.compact
            : RevericButtonSize.standard,
        onPressed: locked || session.commandBusy ? null : show,
      ),
    );
  }
}

class _TimelineChoices extends HookWidget {
  const _TimelineChoices(this.session, {required this.mobile});
  final EditingSession session;
  final bool mobile;

  Future<List<EditingSummary>> _list() async {
    try {
      final projects = await session.projects.list(offset: 0, limit: -1);
      return projects.where((s) => s.id != session.editingId).toList();
    } catch (error, stack) {
      _log.error('list failed', error: error, stackTrace: stack);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final choices = useFuture(useMemoized(_list, [session]));
    final pending = useState<MediaCancellation?>(null);
    final failure = useState<String?>(null);
    useEffect(
      () => () {
        final token = pending.value;
        if (token != null && !token.cancelled) {
          unawaited(token.cancel());
        }
      },
      [pending],
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final busy = pending.value != null;
    Future<void> insert(String id, bool follow) async {
      if (pending.value != null || session.commandBusy || session.readOnly) {
        return;
      }
      final doc = session.document!;
      final token = MediaCancellation();
      final release = session.retain();
      pending.value = token;
      failure.value = null;
      try {
        final next = await NestedTimelineOrchestrator(
          session.projects as EditingService,
          token,
        ).insert(doc, parentId: session.editingId, childId: id, follow: follow);
        if (token.cancelled ||
            !context.mounted ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        if (session.document != doc || session.commandBusy) {
          throw const EditingConflict();
        }
        session.commit(next);
        session.select(next.mainClips.last.id);
        Navigator.of(context).pop();
      } catch (error, stack) {
        if (token.cancelled) {
          return;
        }
        _log.error('insert failed', error: error, stackTrace: stack);
        if (context.mounted) {
          failure.value = error is EditingConflict
              ? LocaleKeys.editingConflict
              : LocaleKeys.editingNestFailed;
        }
      } finally {
        release();
        if (context.mounted) {
          pending.value = null;
        }
      }
    }

    final cancel = RevericButton.secondary(
      label: context.t(LocaleKeys.commonCancel),
      onPressed: () {
        unawaited(pending.value?.cancel());
        Navigator.of(context).pop();
      },
    );
    final rows = choices.data;
    final Widget content;
    if (choices.hasError) {
      content = Text(context.t(LocaleKeys.commonLoadFailed));
    } else if (rows == null || busy) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) Text(context.t(LocaleKeys.editingRendering)),
          const LinearProgressIndicator(),
        ],
      );
    } else if (rows.isEmpty) {
      content = Text(context.t(LocaleKeys.editingNestEmpty));
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (failure.value case final key?)
            Text(context.t(key), style: typo.ui.copyWith(color: colors.error)),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: rows.length,
              itemBuilder: (_, index) {
                final row = rows[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: RevericSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.title.isEmpty ? row.id : row.title,
                        style: typo.uiSemibold,
                      ),
                      Text(
                        row.ratio,
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                      const SizedBox(height: RevericSpacing.sm),
                      Wrap(
                        spacing: RevericSpacing.sm,
                        runSpacing: RevericSpacing.sm,
                        children: [
                          RevericButton.secondary(
                            label: context.t(LocaleKeys.editingNestFixed),
                            onPressed: () => insert(row.id, false),
                          ),
                          Tooltip(
                            message: context.t(LocaleKeys.editingNestFollow),
                            child: RevericButton.primary(
                              label: context.t(LocaleKeys.editingNestLatest),
                              onPressed: () => insert(row.id, true),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    }
    if (mobile) {
      return Padding(
        padding: const EdgeInsets.all(RevericSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: content),
            const SizedBox(height: RevericSpacing.md),
            cancel,
          ],
        ),
      );
    }
    return RevericDialog.panel(
      title: Text(context.t(LocaleKeys.editingNest)),
      content: SizedBox(width: RevericSizes.dialogWidth, child: content),
      actions: [cancel],
    );
  }
}
