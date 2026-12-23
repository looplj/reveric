// 职责: 移动端连接电脑：内嵌扫码或手动输入 IP 与配对码，等待电脑确认，并说明连接成功、连不上、配对码过期或被拒绝的结果。
// 关联文件:
//   lib/mobile/features/remote_access/devices_screen.dart
//   lib/mobile/features/remote_access/common.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/services/remote_access/client.dart
//   lib/shared/localization/locale_keys.dart
//   lib/shared/components/reveric_text_field.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_zxing/scanner.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/services/remote_access/client.dart';
import '../../../shared/services/remote_access/pairing.dart';
import '../../../shared/theme/theme.dart';
import '../../../third/form/flutter_hook_form.dart';
import '../../providers/tab_providers.dart';
import 'common.dart';

final _log = AppLogger.forModule('RemotePairing');

Future<void> showMobileRemotePairPage(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const MobileRemotePairPage()),
  );
}

/// 切到作品页浏览这台电脑，并关闭设置里叠加的页面。
void openRemoteWorks(BuildContext context, WidgetRef ref, String id) {
  ref.read(mobileWorksSourceProvider.notifier).set((sourceId: id));
  ref.read(mobileTabIndexProvider.notifier).set(MobileTab.works);
  Navigator.of(context).popUntil((route) => route.isFirst);
}

enum _PairStep { scan, manual, waiting, done, unreachable, expired, denied }

enum _ManualField implements FieldSchema {
  ip,
  code;

  // 校验文案需要 context，放在字段的 validator 中。
  @override
  List<Validator<dynamic>>? get validators => null;
}

class MobileRemotePairPage extends HookConsumerWidget {
  const MobileRemotePairPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = useState(_PairStep.scan);
    // 记录本次用的是扫码还是手动输入，结果页据此返回对应入口。
    final manual = useState(false);
    final invitation = useState<PairingInvitation?>(null);
    final paired = useState<PairedDevice?>(null);
    final invalid = useState(false);
    final form = useForm<_ManualField>();
    final ipController = useTextEditingController();
    final codeController = useTextEditingController();
    final phone = ref.watch(remoteAccessProvider.select((s) => s.name));
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    Future<void> pair(PairingInvitation invite) async {
      invitation.value = invite;
      step.value = _PairStep.waiting;
      _PairStep result;
      PairedDevice? device;
      try {
        device = await ref.read(remoteAccessProvider.notifier).pair(invite);
        result = _PairStep.done;
      } on PairingCancelled {
        return;
      } on AccessDenied {
        result = _PairStep.denied;
      } on InvitationExpired {
        result = _PairStep.expired;
      } catch (error, stack) {
        _log.error('Pairing failed: ${error.runtimeType}', stackTrace: stack);
        result = _PairStep.unreachable;
      }
      if (context.mounted) {
        paired.value = device;
        step.value = result;
      }
    }

    void detect(String raw) {
      if (step.value != _PairStep.scan) {
        return;
      }
      final PairingInvitation invite;
      try {
        invite = PairingInvitation.parse(raw);
      } catch (_) {
        invalid.value = true;
        return;
      }
      invalid.value = false;
      manual.value = false;
      pair(invite);
    }

    void submitManual() {
      if (!form.validate()) {
        return;
      }
      manual.value = true;
      pair(
        PairingInvitation.manual(
          InternetAddress.tryParse(ipController.text.trim())!,
          codeController.text,
        ),
      );
    }

    void restart() {
      invalid.value = false;
      step.value = manual.value ? _PairStep.manual : _PairStep.scan;
    }

    final invite = invitation.value;
    // 手动输入在配对成功前不知道电脑名称，先用 IP 代替。
    final name = {
      'name':
          paired.value?.name ??
          invite?.name ??
          invite?.addresses.first.host ??
          '',
    };
    final restartLabel = context.t(
      manual.value
          ? LocaleKeys.settingsRemoteReenter
          : LocaleKeys.settingsRemoteRescan,
    );
    final restartButton = RevericButton.primary(
      label: restartLabel,
      icon: manual.value ? null : RevericIcons.scan,
      onPressed: restart,
    );
    final Widget body = switch (step.value) {
      _PairStep.scan => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(RevericRadius.x2l),
              child: SizedBox.square(
                dimension: 280,
                child: _Scanner(onDetect: detect),
              ),
            ),
          ),
          if (invalid.value) ...[
            const SizedBox(height: RevericSpacing.md),
            Text(
              context.t(LocaleKeys.settingsRemoteInvalidCode),
              textAlign: TextAlign.center,
              style: typo.uiSmall.copyWith(color: colors.error),
            ),
          ],
          const SizedBox(height: RevericSpacing.x3l),
          RemoteInfoList(
            items: [
              for (final (index, key) in const [
                LocaleKeys.settingsRemoteScanStepAdd,
                LocaleKeys.settingsRemoteScanStepAim,
                LocaleKeys.settingsRemoteScanStepConfirm,
              ].indexed)
                (leading: _StepNumber(index + 1), text: context.t(key)),
            ],
          ),
          const SizedBox(height: RevericSpacing.xl),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: RevericSpacing.xs,
            children: [
              RevericIcon(
                RevericIcons.wifi_high,
                size: 14,
                color: colors.textSubtle,
              ),
              Flexible(
                child: Text(
                  context.t(LocaleKeys.settingsRemoteSameWifi),
                  textAlign: TextAlign.center,
                  style: typo.uiSmall.copyWith(color: colors.textSubtle),
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          Center(
            child: RevericButton.text(
              label: context.t(LocaleKeys.settingsRemoteManualEntry),
              onPressed: () {
                invalid.value = false;
                step.value = _PairStep.manual;
              },
            ),
          ),
        ],
      ),
      _PairStep.manual => HookedForm(
        form: form,
        child: _ManualEntry(
          ip: ipController,
          code: codeController,
          onSubmit: submitManual,
          onScan: () => step.value = _PairStep.scan,
        ),
      ),
      _PairStep.waiting => RemoteNotice(
        icon: RevericIcons.desktop,
        tone: colors.accent,
        title: context.t(
          LocaleKeys.settingsRemoteWaitingTitle,
          namedArgs: name,
        ),
        description: context.t(
          LocaleKeys.settingsRemoteWaitingBody,
          namedArgs: {'phone': phone},
        ),
        children: [
          const SizedBox(height: RevericSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: RevericSpacing.sm,
            children: [
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.accent,
                ),
              ),
              Text(
                context.t(LocaleKeys.settingsRemoteWaitingStatus),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.x3l),
          Center(
            child: RevericButton.secondary(
              label: context.t(LocaleKeys.commonCancel),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
      _PairStep.done => RemoteNotice(
        icon: RevericIcons.check_circle,
        tone: colors.success,
        title: context.t(LocaleKeys.settingsRemoteDoneTitle, namedArgs: name),
        description: context.t(LocaleKeys.settingsRemoteLan),
        children: [
          const SizedBox(height: RevericSpacing.x2l),
          RemoteInfoList(
            items: [
              (
                leading: remoteInfoIcon(RevericIcons.check, colors.success),
                text: context.t(LocaleKeys.settingsRemoteScopeWorks),
              ),
              (
                leading: remoteInfoIcon(RevericIcons.check, colors.success),
                text: context.t(LocaleKeys.settingsRemoteScopeChat),
              ),
              (
                leading: remoteInfoIcon(
                  RevericIcons.lock_simple,
                  colors.textMuted,
                ),
                text: context.t(LocaleKeys.settingsRemoteScopeNoEdit),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.x3l),
          RevericButton.primary(
            label: context.t(LocaleKeys.settingsRemoteViewWorks),
            onPressed: () => openRemoteWorks(context, ref, paired.value!.id),
          ),
        ],
      ),
      _PairStep.unreachable => RemoteNotice(
        icon: RevericIcons.wifi_slash,
        tone: colors.textSubtle,
        title: context.t(
          LocaleKeys.settingsRemoteUnreachableTitle,
          namedArgs: name,
        ),
        description: context.t(LocaleKeys.settingsRemoteUnreachableBody),
        children: [
          const SizedBox(height: RevericSpacing.x2l),
          RemoteInfoList(
            items: [
              for (final key in const [
                LocaleKeys.settingsRemoteReasonSameWifi,
                LocaleKeys.settingsRemoteReasonGuest,
                LocaleKeys.settingsRemoteReasonFirewall,
                LocaleKeys.settingsRemoteReasonLocalNetwork,
              ])
                (
                  leading: remoteInfoIcon(
                    RevericIcons.info_outline,
                    colors.textMuted,
                  ),
                  text: context.t(key),
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.x3l),
          Row(
            spacing: RevericSpacing.md,
            children: [
              Expanded(
                child: RevericButton.secondary(
                  label: restartLabel,
                  onPressed: restart,
                ),
              ),
              Expanded(
                child: RevericButton.primary(
                  label: context.t(LocaleKeys.commonRetry),
                  icon: RevericIcons.arrows_clockwise,
                  onPressed: () => pair(invitation.value!),
                ),
              ),
            ],
          ),
        ],
      ),
      // 手动输入时配对码输错和过期是同一个结果，文案按配对码说明。
      _PairStep.expired => RemoteNotice(
        icon: RevericIcons.clock,
        tone: colors.warningText,
        title: context.t(
          manual.value
              ? LocaleKeys.settingsRemoteCodeWrongTitle
              : LocaleKeys.settingsRemoteExpiredTitle,
        ),
        description: context.t(
          manual.value
              ? LocaleKeys.settingsRemoteCodeWrongBody
              : LocaleKeys.settingsRemoteExpiredBody,
        ),
        children: [
          const SizedBox(height: RevericSpacing.x3l),
          Center(child: restartButton),
        ],
      ),
      _PairStep.denied => RemoteNotice(
        icon: RevericIcons.block_outlined,
        tone: colors.error,
        title: context.t(LocaleKeys.settingsRemoteDeniedTitle),
        description: context.t(
          manual.value
              ? LocaleKeys.settingsRemoteDeniedBodyManual
              : LocaleKeys.settingsRemoteDeniedBody,
        ),
        children: [
          const SizedBox(height: RevericSpacing.x3l),
          Center(child: restartButton),
        ],
      ),
    };

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        backgroundColor: colors.surfaceDim,
        elevation: 0,
        leading: IconButton(
          icon: RevericIcon(RevericIcons.arrow_back, color: colors.textPrimary),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          context.t(LocaleKeys.settingsRemoteConnectComputer),
          style: typo.heading2.copyWith(color: colors.textPrimary),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.x4l,
            RevericSpacing.lg,
            RevericSpacing.x4l,
            RevericSpacing.x5l,
          ),
          child: PopScope<void>(
            onPopInvokedWithResult: (didPop, _) {
              if (didPop && step.value == _PairStep.waiting) {
                ref.read(remoteAccessProvider.notifier).cancelPairing();
              }
            },
            child: body,
          ),
        ),
      ),
    );
  }
}

class _ManualEntry extends StatelessWidget {
  const _ManualEntry({
    required this.ip,
    required this.code,
    required this.onSubmit,
    required this.onScan,
  });

  final TextEditingController ip;
  final TextEditingController code;
  final VoidCallback onSubmit;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    Widget label(String key) => Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
      child: Text(
        context.t(key),
        style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.t(LocaleKeys.settingsRemoteManualHint),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: RevericSpacing.x2l),
        label(LocaleKeys.settingsRemoteManualIp),
        HookedFormField<_ManualField, String>(
          fieldHook: _ManualField.ip,
          validator: (value) =>
              InternetAddress.tryParse(value?.trim() ?? '') == null
              ? context.t(LocaleKeys.settingsRemoteManualInvalidIp)
              : null,
          builder: (value, onChanged, error) => RevericTextField(
            controller: ip,
            hintText: '192.168.1.8',
            errorText: error,
            autofocus: ip.text.isEmpty,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            onChanged: (v) => onChanged?.call(v),
          ),
        ),
        const SizedBox(height: RevericSpacing.lg),
        label(LocaleKeys.settingsRemoteManualCode),
        HookedFormField<_ManualField, String>(
          fieldHook: _ManualField.code,
          validator: (value) => RegExp(r'^\d{6}$').hasMatch(value ?? '')
              ? null
              : context.t(LocaleKeys.settingsRemoteManualInvalidCode),
          builder: (value, onChanged, error) => RevericTextField(
            controller: code,
            hintText: '000000',
            errorText: error,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            onChanged: (v) => onChanged?.call(v),
            onSubmitted: (_) => onSubmit(),
          ),
        ),
        const SizedBox(height: RevericSpacing.x3l),
        RevericButton.primary(
          label: context.t(LocaleKeys.commonConnect),
          onPressed: onSubmit,
        ),
        const SizedBox(height: RevericSpacing.md),
        Center(
          child: RevericButton.text(
            label: context.t(LocaleKeys.settingsRemoteScanInstead),
            icon: RevericIcons.scan,
            onPressed: onScan,
          ),
        ),
      ],
    );
  }
}

/// 扫码步骤才挂载；离开扫码步骤时释放摄像头。
class _Scanner extends HookWidget {
  const _Scanner({required this.onDetect});

  final ValueChanged<String> onDetect;

  @override
  Widget build(BuildContext context) {
    final controller = useMemoized(
      () => ScannerController(formats: {BarcodeFormat.qrCode}),
    );
    useEffect(() => controller.dispose, [controller]);
    return BarcodeScanner(
      controller: controller,
      onDetect: (capture) => onDetect(capture.barcode.text),
    );
  }
}

class _StepNumber extends StatelessWidget {
  const _StepNumber(this.number);

  final int number;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: colors.selected, shape: BoxShape.circle),
      child: Text(
        '$number',
        style: typo.uiSmallSemibold.copyWith(color: colors.accentWarm),
      ),
    );
  }
}
