// 职责: 在全屏横屏路由打开剪辑工程，返回前完成共享剪辑区的保存。
// 关联文件:
//   lib/shared/components/landscape_scope.dart
//   lib/shared/widgets/editing/region.dart
//   lib/mobile/features/editing/host.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/components/landscape_scope.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/editing/region.dart';
import '../../../shared/widgets/editing/support.dart';
import 'host.dart';

class MobileEditingPage extends HookWidget {
  const MobileEditingPage({
    super.key,
    required this.path,
    required this.novelId,
    required this.editingId,
    this.episodeId,
  });

  final String path;
  final String novelId;
  final String editingId;
  final String? episodeId;

  @override
  Widget build(BuildContext context) {
    final flush = useRef<Future<void> Function()?>(null);
    final allowPop = useState(false);
    final closing = useRef(false);
    const platform = MobileEditingPlatform();

    Future<void> pop() async {
      if (allowPop.value) {
        return;
      }
      allowPop.value = true;
      await WidgetsBinding.instance.endOfFrame;
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }

    Future<void> close() async {
      if (closing.value || allowPop.value) {
        return;
      }
      closing.value = true;
      try {
        await flush.value?.call();
        if (context.mounted) {
          await pop();
        }
      } finally {
        closing.value = false;
      }
    }

    return LandscapeScope(
      child: PopScope(
        canPop: allowPop.value,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            unawaited(editingRun(context, close));
          }
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: RevericTheme.colorsOf(context).canvas,
          body: SafeArea(
            top: false,
            child: EditingRegion(
              key: ValueKey((path, novelId, editingId)),
              novelId: novelId,
              identity: (path: path, episodeId: episodeId),
              editingId: editingId,
              platform: platform,
              onClose: () => unawaited(pop()),
              registerFlush: (value) => flush.value = value,
            ),
          ),
        ),
      ),
    );
  }
}
