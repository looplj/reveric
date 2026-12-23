// 职责: 移动端底部 Tab 与作品页子 Tab 的全局状态 — 供页面内跳转其它 Tab 或作品库。
// 关联文件:
//   lib/mobile/app.dart
//   lib/mobile/pages/works_page.dart
//   lib/mobile/widgets/tab_bar.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/models/content_kind.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/remote_access_providers.dart';

/// 底部 Tab 索引常量（与 [MobileApp] 的 PageView 顺序一致）。
abstract final class MobileTab {
  static const home = 0;
  static const works = 1;
  static const assistant = 2;
  static const settings = 3;
}

class _MobileTabIndexNotifier extends Notifier<int> {
  @override
  int build() => MobileTab.home;

  void set(int index) => state = index;
}

/// 当前底部 Tab 索引。页面内可 `ref.read(mobileTabIndexProvider.notifier).set(...)` 切换。
final mobileTabIndexProvider = NotifierProvider<_MobileTabIndexNotifier, int>(
  _MobileTabIndexNotifier.new,
);

class _MobileWorksKindNotifier extends Notifier<String> {
  @override
  String build() => contentKindNovel;

  void set(String contentKind) => state = contentKind;
}

/// 作品 Tab 内当前选中的子库（小说 / 剧本 / 画布）。
final mobileWorksKindProvider =
    NotifierProvider<_MobileWorksKindNotifier, String>(
      _MobileWorksKindNotifier.new,
    );

class _MobileWorksSourceNotifier extends Notifier<SourceRef> {
  @override
  SourceRef build() {
    ref.listen(remoteAccessProvider, (_, next) {
      if (state != localSource && !next.peers.containsKey(state.sourceId)) {
        state = localSource;
      }
    });
    return localSource;
  }

  void set(SourceRef source) => state = source;
}

/// 作品 Tab 当前浏览的设备。移除配对后回到本机。
final mobileWorksSourceProvider =
    NotifierProvider<_MobileWorksSourceNotifier, SourceRef>(
      _MobileWorksSourceNotifier.new,
    );
