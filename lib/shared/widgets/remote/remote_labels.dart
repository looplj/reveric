// 职责: 远程访问在桌面和移动端共用的设备展示：平台名、连接时长、连接状态、设备图标和自适应改名弹层。
// 关联文件:
//   lib/shared/services/remote_access/client.dart
//   lib/shared/services/remote_access/pairing.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/widgets/novel/library_shelf_labels.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
//   .agents/rules/hooks.md

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/remote_access_providers.dart';
import '../../services/remote_access/client.dart';
import '../../services/remote_access/pairing.dart';
import '../../theme/theme.dart';
import '../../utils/platform.dart';
import '../../../mobile/widgets/sheet.dart';
import '../novel/library_shelf_labels.dart';

String remotePlatformName(String platform) => switch (platform) {
  'macos' => 'macOS',
  'ios' => 'iOS',
  'android' => 'Android',
  'windows' => 'Windows',
  'linux' => 'Linux',
  _ => platform,
};

String remoteDeviceIcon(String platform) =>
    platform == 'android' || platform == 'ios'
    ? RevericIcons.device_mobile
    : RevericIcons.desktop;

/// 已连接多久，按分钟或小时取整。
String remoteDuration(BuildContext context, DateTime since) {
  final elapsed = DateTime.now().difference(since);
  if (elapsed.inHours >= 1) {
    return context.t(
      LocaleKeys.settingsRemoteHours,
      namedArgs: {'count': '${elapsed.inHours}'},
    );
  }
  return context.t(
    LocaleKeys.settingsRemoteMinutes,
    namedArgs: {'count': '${math.max(1, elapsed.inMinutes)}'},
  );
}

/// 「平台 · 上次连接 X」；从未连上时只显示平台。
String remoteLastSeen(BuildContext context, PairedDevice peer) {
  final platform = remotePlatformName(peer.platform);
  final seen = peer.lastSeenAt;
  if (seen == null) {
    return platform;
  }
  return context.t(
    LocaleKeys.settingsRemoteLastSeen,
    namedArgs: {
      'platform': platform,
      'time': formatHomeNovelUpdatedAt(context, seen),
    },
  );
}

Color remoteLinkColor(RevericColors colors, RemoteLink link) => switch (link) {
  RemoteLink.online => colors.success,
  RemoteLink.connecting => colors.warningText,
  RemoteLink.denied => colors.error,
  RemoteLink.offline || RemoteLink.disconnected => colors.textSubtle,
};

String remoteLinkLabel(BuildContext context, RemoteLink link) =>
    context.t(switch (link) {
      RemoteLink.online => LocaleKeys.settingsRemoteLan,
      RemoteLink.connecting => LocaleKeys.settingsRemoteLinkConnecting,
      RemoteLink.offline => LocaleKeys.settingsRemoteLinkOffline,
      RemoteLink.disconnected => LocaleKeys.settingsRemoteLinkDisconnected,
      RemoteLink.denied => LocaleKeys.settingsRemoteLinkDenied,
    });

/// 按固定间隔重建，用于倒计时和「已连接 N 分钟」。
void useRemoteTick(Duration period) {
  final tick = useState(0);
  useEffect(() {
    final timer = Timer.periodic(period, (_) => tick.value++);
    return timer.cancel;
  }, [period]);
}

class RemoteStatusDot extends StatelessWidget {
  const RemoteStatusDot({
    super.key,
    required this.color,
    this.size = RevericSizes.statusDotSize,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 设备图标方块，右下角可带连接状态圆点；圆点描边取所在背景色，避免和方块粘连。
class RemoteDeviceIcon extends StatelessWidget {
  const RemoteDeviceIcon({
    super.key,
    required this.icon,
    this.dot,
    this.size = 32,
    this.ring,
  });

  final String icon;
  final Color? dot;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(RevericRadius.large),
            ),
            child: RevericIcon(
              icon,
              size: size / 2,
              color: colors.textSecondary,
            ),
          ),
          if (dot case final dot?)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: RevericSizes.statusDotSizeMobile + 4,
                height: RevericSizes.statusDotSizeMobile + 4,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  border: Border.all(color: ring ?? colors.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<String?> _showRemoteDeviceNameDialog(
  BuildContext context,
  String currentName,
) {
  if (isMobilePlatform(Theme.of(context).platform)) {
    final theme = RevericTheme.of(context);
    return showMobileSheet<String>(
      context: context,
      wide: true,
      builder: (_) => RevericTheme(
        data: theme,
        child: _RemoteDeviceNameDialog(initialName: currentName, asSheet: true),
      ),
    );
  }
  return showRevericDialog<String>(
    context: context,
    builder: (_) => _RemoteDeviceNameDialog(initialName: currentName),
  );
}

class _RemoteDeviceNameDialog extends HookWidget {
  const _RemoteDeviceNameDialog({
    required this.initialName,
    this.asSheet = false,
  });

  final String initialName;
  final bool asSheet;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: initialName);

    void submit() {
      final value = controller.text.trim();
      if (value.isNotEmpty) {
        Navigator.of(context).pop(value);
      }
    }

    final title = context.t(LocaleKeys.settingsRemoteDeviceName);
    final field = RevericTextField(
      controller: controller,
      autofocus: true,
      onSubmitted: (_) => submit(),
    );
    final actions = [
      RevericButton.secondary(
        label: context.t(LocaleKeys.commonCancel),
        onPressed: () => Navigator.of(context).pop(),
      ),
      RevericButton.primary(
        label: context.t(LocaleKeys.commonSave),
        onPressed: submit,
      ),
    ];
    if (!asSheet) {
      return RevericDialog(title: title, content: field, actions: actions);
    }
    return MobileSheetScaffold(
      header: MobileSheetHeader(
        title: title,
        closeButton: RevericIconButton(
          icon: RevericIcons.close,
          tooltip: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: RevericSpacing.sm,
        children: actions,
      ),
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.lg),
        child: SingleChildScrollView(child: field),
      ),
    );
  }
}

/// 修改本机在远程访问中显示的名称；写入失败时提示。
Future<void> renameRemoteDevice(BuildContext context, WidgetRef ref) async {
  final current = ref.read(remoteAccessProvider).name;
  final name = await _showRemoteDeviceNameDialog(context, current);
  if (name == null || name == current) {
    return;
  }
  try {
    await ref.read(remoteAccessProvider.notifier).rename(name);
  } catch (_) {
    if (context.mounted) {
      showRemoteUpdateFailed(context);
    }
  }
}

void showRemoteUpdateFailed(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(context.t(LocaleKeys.settingsRemoteUpdateFailed))),
  );
}
