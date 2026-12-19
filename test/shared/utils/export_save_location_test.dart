// 职责: 验证 Windows 确认保存时能解析类型索引 0，并保持其他桌面平台的选择行为。
// 关联文件:
//   lib/shared/utils/export_save_location.dart

// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/utils/export_save_location.dart';

class _SavePanel extends FileSelectorPlatform {
  bool cancel = false;
  String? name;
  List<XTypeGroup>? groups;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    name = options.suggestedName;
    groups = acceptedTypeGroups;
    if (cancel) {
      return null;
    }
    // 模拟用户确认后 Windows 原生面板返回第一个文件类型。
    return FileSaveLocation(
      'chosen',
      activeFilter: defaultTargetPlatform == TargetPlatform.windows
          ? acceptedTypeGroups![0]
          : null,
    );
  }
}

void main() {
  late _SavePanel panel;

  setUp(() {
    final previous = FileSelectorPlatform.instance;
    final platform = debugDefaultTargetPlatformOverride;
    addTearDown(() {
      FileSelectorPlatform.instance = previous;
      debugDefaultTargetPlatformOverride = platform;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    FileSelectorPlatform.instance = panel = _SavePanel();
  });

  test(
    'Windows preserves the suggested name and selects its final extension',
    () async {
      for (final entry in {
        '图片🎬.PNG': 'png',
        '成片 v1.mp4': 'mp4',
        '旁白.wav': 'wav',
        '场景.director.json': 'json',
        'agent_skills.zip': 'zip',
      }.entries) {
        final result = await getExportSaveLocation(suggestedName: entry.key);
        expect(panel.name, entry.key);
        expect(result!.path, 'chosen');
        expect(result.activeFilter!.extensions, [entry.value]);
      }
    },
  );

  test(
    'Windows offers all files when the suffix cannot be used as a filter',
    () async {
      for (final name in ['素材', '素材.', '素材.png;jpg']) {
        final result = await getExportSaveLocation(suggestedName: name);
        expect(panel.name, name);
        expect(result!.activeFilter!.allowsAny, isTrue);
      }
    },
  );

  test('cancelling returns no destination', () async {
    panel.cancel = true;
    expect(await getExportSaveLocation(suggestedName: '图.png'), isNull);
  });

  test('macOS and Linux retain unrestricted save panels', () async {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = platform;
      await getExportSaveLocation(suggestedName: '封面.jpg');
      expect(panel.name, '封面.jpg');
      expect(panel.groups, isEmpty);
    }
  });
}
