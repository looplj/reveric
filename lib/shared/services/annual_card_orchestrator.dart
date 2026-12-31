// 职责: 保存年度卡片 PNG，桌面由系统选择位置，移动端通过临时副本调用系统分享。
// 关联文件:
//   lib/shared/widgets/annual_report/card.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../logger/app_logger.dart';

final _log = AppLogger.forModule('AnnualCard');

class AnnualCardOrchestrator {
  static bool get usesShareSheet => Platform.isAndroid || Platform.isIOS;

  Future<bool> export(Uint8List png, int year, {Rect? shareOrigin}) async {
    final name = 'Reveric-$year.png';
    _log.info(
      'export platform=${Platform.operatingSystem} stage=start resource=png count=1',
    );
    if (usesShareSheet) {
      final dir = await (await getTemporaryDirectory()).createTemp('annual_');
      try {
        final file = await File(
          '${dir.path}/$name',
        ).writeAsBytes(png, flush: true);
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'image/png')],
            sharePositionOrigin: shareOrigin,
          ),
        );
        _log.info('export stage=share result=${result.status.name}');
        return result.status == ShareResultStatus.success;
      } finally {
        await dir.delete(recursive: true);
      }
    }
    final target = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'PNG',
          extensions: ['png'],
          uniformTypeIdentifiers: ['public.png'],
        ),
      ],
    );
    if (target == null) {
      _log.info('export stage=select result=cancelled');
      return false;
    }
    await File(target.path).writeAsBytes(png, flush: true);
    _log.info('export stage=write result=success count=1');
    return true;
  }
}
