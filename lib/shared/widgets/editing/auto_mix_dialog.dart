// 职责: 统一桌面弹窗与移动面板的自动混音应用、取消和清除。
// 关联文件:
//   lib/shared/services/editing/auto_mix.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/widgets/editing/timeline.dart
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
import '../../services/editing/auto_mix.dart';
import '../../services/editing/service.dart';
import '../../services/editing/session.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import 'host.dart';

final _log = AppLogger.forModule('EditingAutoMix');

Future<void> showEditingAutoMix(
  BuildContext context,
  EditingSession session,
  EditingPanelPresenter? presenter,
) async {
  if (presenter != null) {
    await presenter(
      context,
      session,
      (sheet) => (
        title: sheet.t(LocaleKeys.editingAutoMix),
        body: _MixControls(session, mobile: true),
      ),
    );
    return;
  }
  await showRevericDialog<void>(
    context: context,
    builder: (_) => _MixControls(session, mobile: false),
  );
}

class _MixControls extends HookWidget {
  const _MixControls(this.session, {required this.mobile});
  final EditingSession session;
  final bool mobile;

  @override
  Widget build(BuildContext context) {
    useListenable(session);
    final pending = useState<MediaCancellation?>(null);
    final error = useState<String?>(null);
    useEffect(
      () => () {
        final token = pending.value;
        if (token != null && !token.cancelled) {
          unawaited(token.cancel());
        }
      },
      [pending],
    );
    final busy = pending.value != null;
    final doc = session.document!;
    final mix = doc.autoMix;
    final disabled = busy || session.commandBusy || session.readOnly;

    Future<void> apply({bool clear = false}) async {
      if (disabled || pending.value != null) {
        return;
      }
      final token = MediaCancellation();
      final release = session.retain();
      pending.value = token;
      error.value = null;
      try {
        final result = clear
            ? null
            : await analyzeEditingMix(
                session.projects,
                doc,
                cancellation: token,
                targetLufs: mix?.targetLufs ?? -16,
                duckDb: mix?.duckDb ?? 10,
              );
        if (!context.mounted ||
            token.cancelled ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        if (session.document != doc || session.commandBusy) {
          throw const EditingConflict();
        }
        if (result != null && !result.hasDialogue) {
          error.value = LocaleKeys.editingAutoMixNoVoice;
          return;
        }
        session.commit(doc.copyWith(autoMix: result, clearAutoMix: clear));
        Navigator.of(context).pop();
      } catch (exception, stack) {
        if (token.cancelled) {
          return;
        }
        _log.error('apply failed', error: exception, stackTrace: stack);
        if (context.mounted) {
          error.value = switch (exception) {
            EditingConflict() => LocaleKeys.editingConflict,
            EditingSourceProblem() => LocaleKeys.editingSourceMissing,
            _ => LocaleKeys.editingAutoMixFailed,
          };
        }
      } finally {
        release();
        if (context.mounted) {
          pending.value = null;
        }
      }
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.t(LocaleKeys.editingAutoMixHint)),
        if (error.value case final key?) ...[
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(key),
            style: RevericTheme.typographyOf(
              context,
            ).ui.copyWith(color: RevericTheme.colorsOf(context).error),
          ),
        ],
      ],
    );
    final actions = [
      if (mix != null)
        RevericButton.text(
          label: context.t(LocaleKeys.editingAutoMixClear),
          onPressed: disabled ? null : () => apply(clear: true),
        ),
      RevericButton.secondary(
        label: context.t(LocaleKeys.commonCancel),
        onPressed: () {
          unawaited(pending.value?.cancel());
          Navigator.of(context).pop();
        },
      ),
      RevericButton.primary(
        label: context.t(LocaleKeys.commonApply),
        loading: busy,
        onPressed: disabled ? null : () => apply(),
      ),
    ];
    if (mobile) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(RevericSpacing.x2l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            content,
            const SizedBox(height: RevericSpacing.x2l),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: RevericSpacing.md,
              runSpacing: RevericSpacing.sm,
              children: actions,
            ),
          ],
        ),
      );
    }
    return RevericDialog(
      title: context.t(LocaleKeys.editingAutoMix),
      content: content,
      actions: actions,
    );
  }
}
