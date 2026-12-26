// 职责: 用户资料编辑 — 桌面用弹窗、移动端用底部弹层修改用户名与头像，头像文件复制到应用支持目录保证持久可访问。
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/components/reveric_button.dart
//   lib/mobile/widgets/sheet.dart
//   lib/mobile/pages/settings_page.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/utils/storage_paths.dart
//   lib/shared/utils/avatar_storage.dart
//   lib/shared/widgets/user_avatar.dart

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../providers/settings_providers.dart';
import '../theme/theme.dart';
import '../utils/avatar_storage.dart';
import '../utils/platform.dart';
import '../utils/route_pop.dart';
import '../utils/storage_paths.dart';
import 'user_avatar.dart';
import '../components/reveric_dialog.dart';
import '../components/reveric_button.dart';
import '../components/reveric_icon_button.dart';
import '../../mobile/widgets/sheet.dart';

final _log = AppLogger.forModule('UserProfileEditDialog');

class UserProfileEditDialog extends HookConsumerWidget {
  const UserProfileEditDialog({super.key, this.asSheet = false});

  final bool asSheet;

  static Future<void> show(BuildContext context) {
    if (isMobilePlatform(Theme.of(context).platform)) {
      final theme = RevericTheme.of(context);
      return showMobileSheet<void>(
        context: context,
        wide: true,
        builder: (_) => RevericTheme(
          data: theme,
          child: const UserProfileEditDialog(asSheet: true),
        ),
      );
    }
    return showRevericDialog<void>(
      context: context,
      builder: (_) => const UserProfileEditDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final settingsAsync = ref.watch(appSettingsProvider);
    final settings = settingsAsync.asData?.value;

    final usernameController = useTextEditingController(
      text: settings?.username ?? '',
    );
    // 选图后先在内存中预览，点「保存」再落盘，避免取消时覆盖原头像，也绕开同路径 imageCache。
    final pickedAvatar = useState<({Uint8List bytes, String extension})?>(null);
    final isPickingRef = useRef(false);
    final isSaving = useState(false);
    // 存储值可能是相对/旧绝对路径；预览统一过 resolveStored 兜底。
    final savedAvatarPath = settings?.avatarPath ?? '';
    final resolvedAvatar = RevericPaths.resolveStored(savedAvatarPath);

    Future<void> pickAvatar() async {
      if (isSaving.value || isPickingRef.value) {
        return;
      }
      isPickingRef.value = true;
      try {
        final result = await openFile(
          acceptedTypeGroups: [
            const XTypeGroup(
              label: 'images',
              // 桌面端按扩展名过滤；iOS 要求 UTI，public.image 覆盖全部图片类型。
              extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
              uniformTypeIdentifiers: ['public.image'],
            ),
          ],
        );
        if (result == null || !context.mounted) {
          return;
        }
        final bytes = await result.readAsBytes();
        if (!context.mounted || bytes.isEmpty) {
          return;
        }
        final ext = _extensionForPickedFile(result);
        pickedAvatar.value = (bytes: bytes, extension: ext);
      } catch (error, stackTrace) {
        _log.error(
          'Failed to read selected avatar image',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        isPickingRef.value = false;
      }
    }

    Future<void> save() async {
      if (isSaving.value) {
        return;
      }
      isSaving.value = true;
      try {
        final notifier = ref.read(appSettingsProvider.notifier);
        final username = usernameController.text.trim();
        final pending = pickedAvatar.value;
        final nextAvatarPath = pending != null
            ? await storeAvatarBytes(
                pending.bytes,
                extension: pending.extension,
              )
            : (RevericPaths.toRelative(savedAvatarPath) ?? savedAvatarPath);
        await notifier.setUsername(username);
        await notifier.setAvatarPath(nextAvatarPath);
        if (context.mounted) {
          popIfRouteCurrent(context);
        }
      } finally {
        if (context.mounted) {
          isSaving.value = false;
        }
      }
    }

    final profileFields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: GestureDetector(
            onTap: pickAvatar,
            child: Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.surfaceDim,
                border: Border.all(color: colors.borderInput, width: 2),
              ),
              // 只让头像跟随昵称输入重建，不牵动输入框。
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: usernameController,
                builder: (_, value, _) => UserAvatar(
                  username: value.text,
                  imagePath: resolvedAvatar,
                  imageBytes: pickedAvatar.value?.bytes,
                  size: 84,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: RevericSpacing.xs),
        Center(
          child: TextButton(
            onPressed: isSaving.value ? null : pickAvatar,
            child: Text(context.t(LocaleKeys.onboardingAvatarSelect)),
          ),
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.onboardingUsernameLabel),
          style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
        ),
        const SizedBox(height: RevericSpacing.xs),
        TextField(
          controller: usernameController,
          enabled: !isSaving.value,
          style: typo.uiSmall.copyWith(color: colors.textPrimary),
          decoration: InputDecoration(
            hintText: context.t(LocaleKeys.onboardingUsernameHint),
            hintStyle: typo.uiSmall.copyWith(color: colors.textMuted),
            filled: true,
            fillColor: colors.canvas,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              borderSide: BorderSide(color: colors.borderInput),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              borderSide: BorderSide(color: colors.borderInput),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              borderSide: BorderSide(color: colors.accent),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.md,
              vertical: RevericSpacing.sm,
            ),
          ),
        ),
      ],
    );
    final actions = [
      RevericButton.secondary(
        label: context.t(LocaleKeys.commonCancel),
        onPressed: isSaving.value ? null : () => Navigator.of(context).pop(),
      ),
      RevericButton.primary(
        label: context.t(LocaleKeys.commonSave),
        loading: isSaving.value,
        onPressed: save,
      ),
    ];
    final content = SizedBox(
      width: asSheet ? double.infinity : 360,
      child: profileFields,
    );

    return PopScope(
      canPop: !isSaving.value,
      child: asSheet
          ? MobileSheetScaffold(
              header: MobileSheetHeader(
                title: context.t(LocaleKeys.onboardingUserProfileTitle),
                closeButton: RevericIconButton(
                  icon: RevericIcons.close,
                  tooltip: context.t(LocaleKeys.commonClose),
                  onPressed: isSaving.value
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
              ),
              footer: Wrap(
                alignment: WrapAlignment.end,
                spacing: RevericSpacing.sm,
                children: actions,
              ),
              child: Padding(
                padding: const EdgeInsets.all(RevericSpacing.lg),
                child: SingleChildScrollView(child: content),
              ),
            )
          : RevericDialog.panel(
              title: Text(context.t(LocaleKeys.onboardingUserProfileTitle)),
              content: content,
              width: 360 + RevericSpacing.x4l * 2,
              actions: actions,
            ),
    );
  }
}

String _extensionForPickedFile(XFile file) {
  final nameExt = p.extension(file.name);
  if (nameExt.isNotEmpty) {
    return nameExt;
  }
  final pathExt = p.extension(file.path);
  if (pathExt.isNotEmpty) {
    return pathExt;
  }
  return switch (file.mimeType?.toLowerCase()) {
    'image/png' => '.png',
    'image/jpeg' || 'image/jpg' => '.jpg',
    'image/webp' => '.webp',
    'image/gif' => '.gif',
    _ => '',
  };
}
