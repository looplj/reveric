// 职责: 移动端应用壳 — 底部 Tab 导航，PageView 切换动效 + KeepAlive 保活各 Tab。
// 关联文件:
//   lib/mobile/widgets/tab_bar.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/mobile/pages/library_page.dart
//   lib/mobile/pages/chat_page.dart
//   lib/mobile/pages/settings_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/onboarding.json
//   assets/translations/zh-CN/onboarding.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../shared/localization/app_localization.dart';
import '../shared/localization/locale_keys.dart';
import '../shared/models/content_kind.dart';
import '../shared/theme/theme.dart';
import '../shared/widgets/guide/tour.dart';
import '../shared/widgets/guide/trigger.dart';
import 'features/agent_skills/global_skill_setup_page.dart';
import 'pages/ai_providers_settings_page.dart';
import 'pages/home_page.dart';
import 'pages/works_page.dart';
import 'pages/chat_page.dart';
import 'pages/settings_page.dart';
import 'pages/subagent_manage_page.dart';
import 'providers/tab_providers.dart';
import 'widgets/tab_bar.dart';

class MobileApp extends HookConsumerWidget {
  const MobileApp({super.key});

  static const _tabSwitchDuration = Duration(milliseconds: 280);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final index = ref.watch(mobileTabIndexProvider);
    final pageController = usePageController(initialPage: index);
    final tabKeys = useMemoized(
      () => List.generate(mobileTabItems.length, (_) => GlobalKey()),
    );
    final worksSubTabKeys = useMemoized(
      () => {
        contentKindNovel: GlobalKey(),
        contentKindScreenplay: GlobalKey(),
        contentKindCanvas: GlobalKey(),
      },
    );
    useAutoGuideTour(
      ref: ref,
      tourId: GuideTourId.home,
      buildSteps: (ctx) => [
        GuideStep(
          id: 'mobile_home_novel',
          targetKey: worksSubTabKeys[contentKindNovel],
          icon: RevericIcons.menu_book_rounded,
          title: ctx.t(LocaleKeys.onboardingGuideHomeNovelTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeNovelBody),
          onBeforeEnter: () {
            ref.read(mobileTabIndexProvider.notifier).set(MobileTab.works);
            ref.read(mobileWorksKindProvider.notifier).set(contentKindNovel);
          },
        ),
        GuideStep(
          id: 'mobile_home_screenplay',
          targetKey: worksSubTabKeys[contentKindScreenplay],
          icon: RevericIcons.movie_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeScreenplayTitle),
          description: ctx.t(
            LocaleKeys.onboardingGuideHomeMobileScreenplayBody,
          ),
          onBeforeEnter: () {
            ref.read(mobileTabIndexProvider.notifier).set(MobileTab.works);
            ref
                .read(mobileWorksKindProvider.notifier)
                .set(contentKindScreenplay);
          },
        ),
        GuideStep(
          id: 'mobile_home_canvas',
          targetKey: worksSubTabKeys[contentKindCanvas],
          icon: RevericIcons.flow_arrow,
          title: ctx.t(LocaleKeys.onboardingGuideHomeCanvasTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeCanvasBody),
          onBeforeEnter: () {
            ref.read(mobileTabIndexProvider.notifier).set(MobileTab.works);
            ref.read(mobileWorksKindProvider.notifier).set(contentKindCanvas);
          },
        ),
        GuideStep(
          id: 'mobile_home_assistant',
          targetKey: tabKeys[MobileTab.assistant],
          icon: RevericIcons.auto_awesome,
          title: ctx.t(LocaleKeys.onboardingGuideHomeMobileAssistantTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeMobileAssistantBody),
          onBeforeEnter: () =>
              ref.read(mobileTabIndexProvider.notifier).set(MobileTab.assistant),
          childTours: const [
            GuideTourId.aiProviders,
            GuideTourId.skills,
            GuideTourId.subagents,
          ],
        ),
        GuideStep(
          id: 'mobile_home_settings',
          targetKey: tabKeys[MobileTab.settings],
          icon: RevericIcons.settings_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeMobileSettingsTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeMobileSettingsBody),
          onBeforeEnter: () =>
              ref.read(mobileTabIndexProvider.notifier).set(MobileTab.settings),
        ),
      ],
      onClosed: (completed) {
        if (!completed) {
          return;
        }
        ref.read(mobileTabIndexProvider.notifier).set(MobileTab.home);
      },
    );
    final followUpRoute = useRef<Route<void>?>(null);
    useOnListenableChange(guideTourChain.current, () {
      if (!context.mounted) {
        return;
      }
      final navigator = Navigator.of(context);
      final target = guideTourChain.current.value;
      final previous = followUpRoute.value;
      if (previous != null) {
        followUpRoute.value = null;
        if (!guideTourChain.lastEndedByCancel && previous.isActive) {
          if (previous.isCurrent) {
            navigator.pop();
          } else {
            navigator.removeRoute(previous);
          }
        }
      }
      final Widget? page = switch (target) {
        GuideTourId.aiProviders => const MobileAiProvidersSettingsPage(),
        GuideTourId.skills => const GlobalSkillSetupPage(),
        GuideTourId.subagents => const MobileExpertTeamPage(),
        GuideTourId.home || null => null,
      };
      if (page == null) {
        return;
      }
      final route = MaterialPageRoute<void>(builder: (_) => page);
      followUpRoute.value = route;
      unawaited(
        navigator.push(route).whenComplete(() {
          if (followUpRoute.value == route) {
            followUpRoute.value = null;
          }
          if (guideTourChain.current.value == target) {
            guideTourChain.cancel();
          }
        }),
      );
    });

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!pageController.hasClients) {
          return;
        }
        final current = pageController.page?.round() ?? index;
        if (current == index) {
          return;
        }
        pageController.animateToPage(
          index,
          duration: _tabSwitchDuration,
          curve: Curves.easeInOutCubic,
        );
      });
      return null;
    }, [index]);

    return Scaffold(
      backgroundColor: colors.canvas,
      body: PageView(
        controller: pageController,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          const _KeepAliveTab(child: MobileHomePage()),
          _KeepAliveTab(child: MobileWorksPage(subTabKeys: worksSubTabKeys)),
          const _KeepAliveTab(child: MobileChatPage()),
          const _KeepAliveTab(child: SettingsPage()),
        ],
      ),
      bottomNavigationBar: MobileTabBar(
        currentIndex: index,
        tabKeys: tabKeys,
        onTap: (i) => ref.read(mobileTabIndexProvider.notifier).set(i),
      ),
    );
  }
}

/// 保活 Tab 子页，对齐原 IndexedStack 的页面状态保留行为。
class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
