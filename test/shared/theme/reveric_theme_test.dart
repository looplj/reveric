// 职责: 验证 Reveric 跨端主题的字体契约与开关状态对比度。
// 关联文件:
//   lib/shared/theme/reveric_theme.dart
//   lib/shared/theme/reveric_typography.dart
//   designs/SYSTEM.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/theme/theme.dart';

void main() {
  const presets = {
    'classic': RevericThemeData.classic,
    'classicDark': RevericThemeData.classicDark,
    'ivory': RevericThemeData.ivory,
    'ivoryDark': RevericThemeData.ivoryDark,
    'reveric': RevericThemeData.reveric,
    'revericDark': RevericThemeData.revericDark,
  };

  for (final preset in presets.entries) {
    test('${preset.key} switch thumb remains visible in both states', () {
      final theme = preset.value.toThemeData().switchTheme;
      for (final selected in [false, true]) {
        final states = <WidgetState>{if (selected) WidgetState.selected};
        final thumb = theme.thumbColor!.resolve(states)!;
        final track = theme.trackColor!.resolve(states)!;
        final luminances = [thumb.computeLuminance(), track.computeLuminance()]
          ..sort();
        final contrast = (luminances.last + 0.05) / (luminances.first + 0.05);

        expect(
          contrast,
          greaterThanOrEqualTo(3),
          reason: 'Switch thumb must be distinguishable; selected=$selected',
        );
      }
    });
  }

  test('default theme keeps Georgia only for manuscript prose tokens', () {
    final themeData = RevericThemeData.reveric;
    final theme = themeData.toThemeData();

    expect(themeData.typography.body.fontFamily, 'Georgia');
    // Georgia 无中文字形，macOS 与 Windows 都要能落到宋体。
    expect(
      themeData.typography.body.fontFamilyFallback,
      containsAll(<String>['Songti SC', 'SimSun']),
    );
    expect(theme.textTheme.displayLarge?.fontFamily, isNot('Georgia'));
    expect(theme.textTheme.headlineMedium?.fontFamily, isNot('Georgia'));
    // Material 输入框默认取 bodyLarge，属于界面元素。
    expect(theme.textTheme.bodyLarge?.fontFamily, isNot('Georgia'));
    expect(theme.textTheme.bodyMedium?.fontFamily, isNot('Georgia'));
    expect(theme.textTheme.labelLarge?.fontFamily, isNot('Georgia'));
  });

  test('mobile typography does not pin mobile text to Georgia', () {
    final themeData = RevericThemeData.reveric.copyWith(
      typography: RevericTypography.mobile,
    );
    final theme = themeData.toThemeData(fontFamily: null);

    expect(theme.textTheme.displayLarge?.fontFamily, isNot('Georgia'));
    expect(theme.textTheme.headlineMedium?.fontFamily, isNot('Georgia'));
    expect(theme.textTheme.bodyLarge?.fontFamily, isNot('Georgia'));
    expect(themeData.typography.body.fontFamily, isNull);
    expect(themeData.typography.bodyItalic.fontFamily, isNull);
    expect(themeData.typography.ui.fontFamily, isNull);
    expect(themeData.typography.display.fontSize, 22);
    expect(themeData.typography.heading2.fontSize, 18);
    expect(themeData.typography.body.fontSize, 14);
    expect(themeData.typography.bodySmall.fontSize, 12);
    expect(themeData.typography.ui.fontSize, 13);
  });

  test(
    'ThemeData and RevericThemeData preserve value equality across rebuilds',
    () {
      for (final preset in presets.entries) {
        expect(
          preset.value.toThemeData(),
          equals(preset.value.toThemeData()),
          reason:
              '${preset.key} toThemeData() must stay equal to avoid AnimatedTheme rebuilds',
        );
      }

      final mobileA = RevericThemeData.reveric.copyWith(
        typography: RevericTypography.mobile,
      );
      final mobileB = RevericThemeData.reveric.copyWith(
        typography: RevericTypography.mobile,
      );
      expect(mobileA, equals(mobileB));
      expect(mobileA.hashCode, equals(mobileB.hashCode));
      expect(mobileA.toThemeData(), equals(mobileB.toThemeData()));

      final customA = resolveThemePalette(
        baseTheme: 'reveric',
        brightness: Brightness.light,
        overrides: const {'accent': '#112233'},
      );
      final customB = resolveThemePalette(
        baseTheme: 'reveric',
        brightness: Brightness.light,
        overrides: const {'accent': '#112233'},
      );
      expect(customA, equals(customB));
      expect(customA.hashCode, equals(customB.hashCode));
      expect(customA.toThemeData(), equals(customB.toThemeData()));
    },
  );

  test(
    'Windows ThemeData pins Segoe UI and Microsoft YaHei fallback on text and all button themes',
    () {
      for (final preset in presets.entries) {
        final theme = preset.value.toThemeData(
          platform: TargetPlatform.windows,
        );

        expect(
          theme.textTheme.bodyMedium?.fontFamily,
          RevericTypography.windowsUiFontFamily,
          reason: '${preset.key} bodyMedium should pin Segoe UI on Windows',
        );
        expect(
          theme.textTheme.bodyMedium?.fontFamilyFallback,
          RevericTypography.windowsUiCjkFallback,
        );
        expect(
          theme.textTheme.labelLarge?.fontFamily,
          RevericTypography.windowsUiFontFamily,
        );
        expect(
          theme.textTheme.labelLarge?.fontFamilyFallback,
          RevericTypography.windowsUiCjkFallback,
        );

        final buttonStyles = <String, ButtonStyle?>{
          'filled': theme.filledButtonTheme.style,
          'elevated': theme.elevatedButtonTheme.style,
          'outlined': theme.outlinedButtonTheme.style,
          'text': theme.textButtonTheme.style,
          'segmented': theme.segmentedButtonTheme.style,
        };
        for (final entry in buttonStyles.entries) {
          final textStyle = entry.value?.textStyle?.resolve(const {});
          expect(
            textStyle?.fontFamily,
            RevericTypography.windowsUiFontFamily,
            reason:
                '${preset.key} ${entry.key} button must not drop fontFamily on Windows',
          );
          expect(
            textStyle?.fontFamilyFallback,
            RevericTypography.windowsUiCjkFallback,
            reason:
                '${preset.key} ${entry.key} button must pin Microsoft YaHei fallback on Windows',
          );
          expect(textStyle?.fontWeight, FontWeight.w600);
        }
      }
    },
  );

  test('explicit fontFamily propagates into all button themes', () {
    final theme = RevericThemeData.reveric.toThemeData(
      fontFamily: 'CustomTestFont',
      platform: TargetPlatform.windows,
    );

    expect(theme.textTheme.bodyMedium?.fontFamily, 'CustomTestFont');
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily,
      'CustomTestFont',
    );
    expect(
      theme.outlinedButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily,
      'CustomTestFont',
    );
    expect(
      theme.textButtonTheme.style?.textStyle?.resolve(const {})?.fontFamily,
      'CustomTestFont',
    );
  });

  testWidgets(
    'Windows OutlinedButton, FilledButton, and typographyOf keep Segoe UI and YaHei fallback',
    (tester) async {
      late RevericTypography resolvedTypo;
      TextStyle? outlinedTextStyle;
      TextStyle? filledTextStyle;

      await tester.pumpWidget(
        MaterialApp(
          theme: RevericThemeData.reveric.toThemeData(
            platform: TargetPlatform.windows,
          ),
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(
              body: Builder(
                builder: (context) {
                  resolvedTypo = RevericTheme.typographyOf(context);
                  return Column(
                    children: [
                      OutlinedButton(
                        onPressed: () {},
                        child: Builder(
                          builder: (buttonContext) {
                            outlinedTextStyle = DefaultTextStyle.of(
                              buttonContext,
                            ).style;
                            return const Text('导入 TXT');
                          },
                        ),
                      ),
                      FilledButton(
                        onPressed: () {},
                        child: Builder(
                          builder: (buttonContext) {
                            filledTextStyle = DefaultTextStyle.of(
                              buttonContext,
                            ).style;
                            return const Text('快速开书');
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(resolvedTypo, equals(RevericTypography.desktopWindows));
      expect(resolvedTypo.uiSmall.fontFamily, 'Segoe UI');
      expect(
        resolvedTypo.uiSmall.fontFamilyFallback,
        RevericTypography.windowsUiCjkFallback,
      );
      expect(resolvedTypo.body.fontFamily, 'Georgia');
      expect(outlinedTextStyle?.fontFamily, 'Segoe UI');
      expect(
        outlinedTextStyle?.fontFamilyFallback,
        RevericTypography.windowsUiCjkFallback,
      );
      expect(filledTextStyle?.fontFamily, 'Segoe UI');
      expect(
        filledTextStyle?.fontFamilyFallback,
        RevericTypography.windowsUiCjkFallback,
      );
    },
  );
}
