// 职责: 展示聊天诊断上传确认，桌面用弹窗、移动端用底部弹层，并提交问题描述与当前会话记录。
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/components/reveric_button.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/providers/ai_providers.dart
//   lib/shared/providers/session_tools.dart
//   lib/shared/providers/upload_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/i18n.md
//   .agents/rules/error-handling.md
import 'dart:io';
import 'dart:convert';
import '../../../providers/upload_providers.dart';

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/app_config.dart' show appVersion;
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/logger/app_logger.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/session_tools.dart';
import 'package:reveric/shared/theme/theme.dart';
import '../../../components/dialog_feedback.dart';
import '../../../components/reveric_dialog.dart';
import '../../../components/reveric_button.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_text_field.dart';
import '../../../../mobile/widgets/sheet.dart';
import '../../../utils/platform.dart';

final _log = AppLogger.forModule('AiChatFeedback');

Future<void> showAiChatFeedbackDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AiChatSessionState sessionState,
  required WorkRef? work,
}) async {
  // 键盘会缩小聊天列表的视口，打开反馈的消息行会被回收。
  final messenger = ScaffoldMessenger.maybeOf(context);
  final success = context.t(LocaleKeys.aiFeedbackSuccess);
  final mobile = isMobilePlatform(Theme.of(context).platform);
  final dialog = _AiChatFeedbackDialog(
    container: ProviderScope.containerOf(ref.context, listen: false),
    sessionState: sessionState,
    work: work,
    asSheet: mobile,
  );
  final theme = RevericTheme.of(context);
  final uploaded = mobile
      ? await showMobileSheet<bool>(
          context: context,
          wide: true,
          builder: (_) => RevericTheme(data: theme, child: dialog),
        )
      : await showRevericDialog<bool>(context: context, builder: (_) => dialog);
  if (uploaded != true || messenger == null) {
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!messenger.mounted) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: DialogToast(
            variant: DialogToastVariant.success,
            child: Text(success),
          ),
        ),
      );
  });
}

class _AiChatFeedbackDialog extends StatefulWidget {
  const _AiChatFeedbackDialog({
    required this.container,
    required this.sessionState,
    required this.work,
    required this.asSheet,
  });

  final ProviderContainer container;
  final AiChatSessionState sessionState;
  final WorkRef? work;
  final bool asSheet;

  @override
  State<_AiChatFeedbackDialog> createState() => _AiChatFeedbackDialogState();
}

class _AiChatFeedbackDialogState extends State<_AiChatFeedbackDialog> {
  late final TextEditingController _descriptionController;
  bool _isUploading = false;
  bool _uploadFailed = false;

  @override
  void initState() {
    super.initState();
    _descriptionController = TextEditingController();
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _upload() async {
    if (_isUploading) {
      return;
    }
    setState(() {
      _isUploading = true;
      _uploadFailed = false;
    });
    try {
      final service = widget.container.read(anonymousUploadServiceProvider);
      final payload = {
        ...await _loadFeedbackContext(
          container: widget.container,
          sessionState: widget.sessionState,
          work: widget.work,
        ),
        'description': _descriptionController.text.trim(),
        'app_version': appVersion,
        'platform': Platform.operatingSystem,
      };
      await service.upload(
        namespace: 'diagnostics',
        fileBytes: utf8.encode(jsonEncode(payload)),
        contentType: 'application/json',
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(true);
      }
    } catch (error, stackTrace) {
      _log.error(
        'Upload feedback failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _uploadFailed = true;
      }
    } finally {
      if (mounted) {
        setState(() => _isUploading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final dialogWidth =
        MediaQuery.sizeOf(context).width.clamp(280.0, 400.0) - 48;
    final errorMessage = _uploadFailed
        ? context.t(LocaleKeys.aiFeedbackFailed)
        : null;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.t(LocaleKeys.aiFeedbackDescription),
          style: typo.body.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: RevericSpacing.lg),
        RevericTextField(
          controller: _descriptionController,
          enabled: !_isUploading,
          errorText: widget.asSheet ? null : errorMessage,
          multiline: true,
          minLines: 3,
          maxLines: 6,
          hintText: context.t(LocaleKeys.aiFeedbackPlaceholder),
        ),
      ],
    );
    final actions = [
      RevericButton.secondary(
        label: context.t(LocaleKeys.commonCancel),
        onPressed: _isUploading ? null : () => Navigator.of(context).pop(),
      ),
      RevericButton.primary(
        label: context.t(
          _isUploading
              ? LocaleKeys.aiFeedbackUploading
              : LocaleKeys.aiFeedbackUpload,
        ),
        loading: _isUploading,
        onPressed: _upload,
      ),
    ];

    return PopScope<bool>(
      canPop: !_isUploading,
      child: widget.asSheet
          ? MobileSheetScaffold(
              header: MobileSheetHeader(
                title: context.t(LocaleKeys.aiFeedbackTitle),
                closeButton: RevericIconButton(
                  icon: RevericIcons.close,
                  tooltip: context.t(LocaleKeys.commonClose),
                  onPressed: _isUploading
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
              ),
              footer: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (errorMessage != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        errorMessage,
                        style: typo.uiSmall.copyWith(color: colors.error),
                      ),
                    ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: RevericSpacing.sm,
                    children: actions,
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(RevericSpacing.lg),
                child: SingleChildScrollView(child: body),
              ),
            )
          : RevericDialog.panel(
              title: Text(context.t(LocaleKeys.aiFeedbackTitle)),
              content: SizedBox(width: dialogWidth, child: body),
              width: dialogWidth + RevericSpacing.x4l * 2,
              actions: actions,
            ),
    );
  }
}

Future<Map<String, dynamic>> _loadFeedbackContext({
  required ProviderContainer container,
  required AiChatSessionState sessionState,
  required WorkRef? work,
}) async {
  final sessionId = sessionState.sessionId;
  if (sessionId == null ||
      sessionId.isEmpty ||
      isTemporaryAiChatSessionId(sessionId)) {
    return {
      'format_version': 2,
      'captured_at': DateTime.now().toUtc().toIso8601String(),
      'message_source': 'memory',
      'session_id': sessionId,
      'title': sessionState.title,
      'model': sessionState.model,
      'message_count': sessionState.messages.length,
      'messages': sessionState.messages
          .map((message) => message.toJson())
          .toList(),
      'sub_sessions': <Map<String, dynamic>>[],
      'session_count': 1,
      'total_message_count': sessionState.messages.length,
    };
  }
  if (work == null) {
    throw StateError('Persisted feedback requires a work.');
  }
  return container.read(sessionToolsProvider(work)).feedback(sessionId);
}
