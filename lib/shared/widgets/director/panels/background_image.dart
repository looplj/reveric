// 职责: 选择本机背景图并在视口显示当前工程引用的图片。
// 关联文件:
//   lib/shared/widgets/director/viewport.dart
//   lib/shared/services/director/background_image.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/director/background_image.dart';
import '../strings.dart';

Future<String?> pickBackgroundImage(BuildContext context) async {
  try {
    return await BackgroundImageOrchestrator().importImage();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'backdrop_import_failed'))),
      );
    }
    return null;
  }
}

class DirectorBackdrop extends HookWidget {
  const DirectorBackdrop(this.digest, {super.key});
  final String digest;

  @override
  Widget build(BuildContext context) {
    final revision = useValueListenable(BackgroundImageOrchestrator.revision);
    final load = useMemoized(() => BackgroundImageOrchestrator().load(digest), [
      digest,
      revision,
    ]);
    final snapshot = useFuture(load, preserveState: false);
    useEffect(
      () => () {
        load.then<void>(
          (image) => image.dispose(),
          onError: (Object _) {
            // 加载失败已由下方视口提示，不存在可释放的图片。
            return;
          },
        );
      },
      [load],
    );
    if (snapshot.hasError) {
      return Center(child: Text(tr(context, 'backdrop_missing')));
    }
    return RawImage(image: snapshot.data, fit: BoxFit.cover);
  }
}
