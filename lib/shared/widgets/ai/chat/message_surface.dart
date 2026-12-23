// 职责: 在作品对话中分离独立的 Express 段，并为每段正文或 Run 结果管理只读界面。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/a2ui/chat_protocol.dart
//   lib/shared/widgets/a2ui/chat_surface.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/performance.md

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../logger/app_logger.dart';
import '../../../models/work_ref.dart';
import '../../../providers/workspace_navigation_provider.dart';
import '../../../theme/theme.dart';
import '../../a2ui/chat_protocol.dart';
import '../../a2ui/chat_surface.dart';
import '../../a2ui/session.dart';

final _log = AppLogger.forModule('ChatSurface');
const _open = '<a2ui>';
const _close = '</a2ui>';
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _ticks = RegExp(r'`+');
final _compactRoot = RegExp(r'^<a2ui>\s*root\s*=');

/// 识别独占一行的起止标签或整段单行表达式。普通消息返回 null，流式时隐藏未闭合块。
/// 文本段保留 Markdown 原文。中断或嵌套的块以空 Express 表示局部错误。
List<({String text, bool express})>? splitChatSurfaces(
  String text, {
  required bool streaming,
}) {
  if (!text.contains(_open) &&
      !(streaming && text.lastIndexOf('<') >= text.length - _open.length)) {
    return null;
  }
  final parts = <({String text, bool express})>[];
  int? body;
  var cursor = 0;
  String? fence;
  var ticks = 0;

  void addText(int end) {
    final value = text.substring(cursor, end);
    if (value.trim().isNotEmpty) {
      parts.add((text: value, express: false));
    }
  }

  for (var start = 0; start < text.length;) {
    final newline = text.indexOf('\n', start);
    final end = newline < 0 ? text.length : newline;
    final next = newline < 0 ? end : end + 1;
    final line = text.substring(start, end);
    final marker = line.trim();
    final indented = line.startsWith('    ') || line.startsWith('\t');
    if (body != null) {
      if (marker == _close) {
        parts.add((text: text.substring(body, start), express: true));
        body = null;
        cursor = next;
      } else if (marker == _open) {
        parts.add((text: '', express: true));
        body = next;
      }
    } else {
      final delimiter = _fence.firstMatch(line)?[1];
      if (fence != null) {
        if (delimiter != null &&
            delimiter.startsWith(fence) &&
            marker == delimiter) {
          fence = null;
        }
      } else if (delimiter != null && ticks == 0) {
        fence = delimiter;
      } else if (!indented && ticks == 0 && marker.startsWith(_open)) {
        if (marker.endsWith(_close)) {
          addText(start);
          final source = marker.substring(
            _open.length,
            marker.length - _close.length,
          );
          parts.add((text: source.trim(), express: true));
          cursor = next;
        } else if (marker == _open) {
          addText(start);
          body = next;
        } else if (!marker.contains(_close) && _compactRoot.hasMatch(marker)) {
          addText(start);
          body = start + line.indexOf(_open) + _open.length;
        } else if (streaming && newline < 0 && !marker.contains(_close)) {
          addText(start);
          body = next;
        }
      } else if (!indented &&
          ticks == 0 &&
          streaming &&
          newline < 0 &&
          marker.isNotEmpty &&
          _open.startsWith(marker)) {
        addText(start);
        body = next;
      } else if (line.contains('`')) {
        for (final run in _ticks.allMatches(line)) {
          if (ticks == 0) {
            ticks = run.end - run.start;
          } else if (ticks == run.end - run.start) {
            ticks = 0;
          }
        }
      }
    }
    start = next;
  }
  if (body != null) {
    if (!streaming) {
      parts.add((text: '', express: true));
    }
  } else if (cursor != 0) {
    addText(text.length);
  } else {
    return null;
  }
  return parts;
}

/// 只从消息内容重新构造组件，不调用工具，也不将展示状态写回会话。
class MessageSurface extends HookWidget {
  const MessageSurface.express({
    super.key,
    required this.work,
    required this.onOpenResource,
    this.onOpenCanvas,
    this.onOpenMedia,
    required this._source,
  }) : _components = null;

  const MessageSurface.components({
    super.key,
    required this.work,
    required this.onOpenResource,
    this.onOpenCanvas,
    this.onOpenMedia,
    required this._components,
  }) : _source = null;

  final WorkRef work;
  final ValueChanged<WorkspaceNavigationRequest>? onOpenResource;
  final ChatOpenCanvasCallback? onOpenCanvas;
  final ValueChanged<String>? onOpenMedia;
  final String? _source;
  final Object? _components;

  @override
  Widget build(BuildContext context) {
    final session = useMemoized<A2uiSurfaceSession?>(() {
      try {
        return _source == null
            ? loadChatComponents(_components)
            : loadChatExpress(_source);
      } on FormatException catch (error, stack) {
        _log.error(
          'Invalid read-only surface',
          error: error,
          stackTrace: stack,
        );
        return null;
      }
    }, [_source, _components]);
    useEffect(
      () => () {
        if (session != null) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => session.dispose(),
          );
        }
      },
      [session],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: session == null
          ? Text(
              context.t(LocaleKeys.a2uiSurfaceUnavailableTitle),
              style: RevericTheme.typographyOf(context).uiSmall.copyWith(
                color: RevericTheme.colorsOf(context).textMuted,
              ),
            )
          : ChatA2uiSurface(
              session: session,
              work: work,
              onOpenResource: onOpenResource,
              onOpenCanvas: onOpenCanvas,
              onOpenMedia: onOpenMedia,
            ),
    );
  }
}
