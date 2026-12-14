// 职责: 在聊天 Markdown 中安全解析当前会话的图片并提供缩放预览。
// 关联文件:
//   lib/shared/widgets/ai/markdown_text.dart
//   lib/shared/services/ai/files/command_paths.dart
//   lib/shared/services/ai/files/session_files.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/file-access.md
import 'dart:io';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_icon_button.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../logger/app_logger.dart';
import '../../../services/ai/files/command_paths.dart';
import '../../../services/ai/files/session_files.dart';
import '../../../theme/theme.dart';

final _log = AppLogger.forModule('ChatInlineImage');
final _webOrData = RegExp(r'^(https?://|data:)', caseSensitive: false);

typedef ChatImageScope = ({String novelId, String sessionId});

ImageBuilder chatImageBuilder(ChatImageScope scope) {
  return (context, url, width, height) {
    if (_webOrData.hasMatch(url)) {
      // 复用库的网络、SVG 和 data URI 解码，外层 imageSpan 已负责点击与布局。
      final span = imageSpan(
        context,
        const GptMarkdownConfig(),
        url: url,
        width: width,
        height: height,
      );
      return (span as WidgetSpan).child;
    }
    return SizedBox(
      width: width,
      height: height,
      child: _SessionImage(scope: scope, path: url),
    );
  };
}

class _SessionImage extends HookWidget {
  const _SessionImage({required this.scope, required this.path});

  final ChatImageScope scope;
  final String path;

  static final _imageName = RegExp(
    r'^[^/\\:]+\.(png|jpe?g|webp|gif|bmp)$',
    caseSensitive: false,
  );

  Future<File> _resolve() async {
    try {
      final files = SessionFiles(novelId: scope.novelId);
      // CommandPaths 也支持绝对路径和同作品的其他会话，正文只允许当前会话。
      final stored = '${files.sessionPath(scope.sessionId)}/';
      final prefix = path.startsWith(stored)
          ? stored
          : 'sessions/${scope.sessionId}/';
      if (!path.startsWith(prefix) ||
          !_imageName.hasMatch(path.substring(prefix.length))) {
        throw const FormatException('Invalid session image path');
      }
      return await CommandPaths(files).resolve(path);
    } catch (error) {
      _log.warning('Session image resolution failed type=${error.runtimeType}');
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final future = useMemoized(_resolve, [scope, path]);
    final snapshot = useFuture(future, preserveState: false);
    if (snapshot.hasError) {
      return Text(context.t(LocaleKeys.aiAttachmentUnavailable));
    }
    final file = snapshot.data;
    if (file == null) {
      return const SizedBox.shrink();
    }
    return Image.file(
      file,
      fit: BoxFit.contain,
      errorBuilder: _unavailable,
      frameBuilder: (context, child, frame, _) {
        if (frame == null) {
          return child;
        }
        return InkWell(onTap: () => _preview(context, file), child: child);
      },
    );
  }

  Widget _unavailable(BuildContext context, Object error, StackTrace? stack) {
    _log.warning('Session image decoding failed type=${error.runtimeType}');
    return Text(context.t(LocaleKeys.aiAttachmentUnavailable));
  }

  Future<void> _preview(BuildContext context, File file) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                child: Image.file(
                  file,
                  fit: BoxFit.contain,
                  errorBuilder: _unavailable,
                ),
              ),
              PositionedDirectional(
                top: RevericSpacing.md,
                end: RevericSpacing.md,
                child: RevericIconButton(
                  icon: RevericIcons.close,
                  tooltip: context.t(LocaleKeys.commonClose),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
