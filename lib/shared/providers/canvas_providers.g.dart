// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'canvas_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(canvasQueries)
final canvasQueriesProvider = CanvasQueriesFamily._();

final class CanvasQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<CanvasQueries>,
          CanvasQueries,
          FutureOr<CanvasQueries>
        >
    with $FutureModifier<CanvasQueries>, $FutureProvider<CanvasQueries> {
  CanvasQueriesProvider._({
    required CanvasQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasQueriesHash();

  @override
  String toString() {
    return r'canvasQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<CanvasQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<CanvasQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return canvasQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasQueriesHash() => r'56a172275d5e13974dd38d82db41f1c588efaa56';

final class CanvasQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<CanvasQueries>, WorkRef> {
  CanvasQueriesFamily._()
    : super(
        retry: null,
        name: r'canvasQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CanvasQueriesProvider call(WorkRef work) =>
      CanvasQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'canvasQueriesProvider';
}

@ProviderFor(canvasCommands)
final canvasCommandsProvider = CanvasCommandsFamily._();

final class CanvasCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<CanvasCommands>,
          CanvasCommands,
          FutureOr<CanvasCommands>
        >
    with $FutureModifier<CanvasCommands>, $FutureProvider<CanvasCommands> {
  CanvasCommandsProvider._({
    required CanvasCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasCommandsHash();

  @override
  String toString() {
    return r'canvasCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<CanvasCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<CanvasCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return canvasCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasCommandsHash() => r'534256502225c38dd4ce0d8c513be0c79b75fdfb';

final class CanvasCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<CanvasCommands>, WorkRef> {
  CanvasCommandsFamily._()
    : super(
        retry: null,
        name: r'canvasCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CanvasCommandsProvider call(WorkRef work) =>
      CanvasCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'canvasCommandsProvider';
}

@ProviderFor(canvases)
final canvasesProvider = CanvasesFamily._();

final class CanvasesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<CanvasEntry>>,
          List<CanvasEntry>,
          Stream<List<CanvasEntry>>
        >
    with
        $FutureModifier<List<CanvasEntry>>,
        $StreamProvider<List<CanvasEntry>> {
  CanvasesProvider._({
    required CanvasesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasesHash();

  @override
  String toString() {
    return r'canvasesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<CanvasEntry>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<CanvasEntry>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return canvases(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasesHash() => r'b55de790d43176c728bf41f9a2a6ec54ddf9acb4';

final class CanvasesFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<CanvasEntry>>, WorkRef> {
  CanvasesFamily._()
    : super(
        retry: null,
        name: r'canvasesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CanvasesProvider call(WorkRef work) =>
      CanvasesProvider._(argument: work, from: this);

  @override
  String toString() => r'canvasesProvider';
}

/// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。

@ProviderFor(canvasSceneReferences)
final canvasSceneReferencesProvider = CanvasSceneReferencesFamily._();

/// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。

final class CanvasSceneReferencesProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, CanvasSceneReference>>,
          Map<String, CanvasSceneReference>,
          FutureOr<Map<String, CanvasSceneReference>>
        >
    with
        $FutureModifier<Map<String, CanvasSceneReference>>,
        $FutureProvider<Map<String, CanvasSceneReference>> {
  /// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。
  CanvasSceneReferencesProvider._({
    required CanvasSceneReferencesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasSceneReferencesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasSceneReferencesHash();

  @override
  String toString() {
    return r'canvasSceneReferencesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Map<String, CanvasSceneReference>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Map<String, CanvasSceneReference>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return canvasSceneReferences(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasSceneReferencesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasSceneReferencesHash() =>
    r'5cd03c1d8d8e8eafe5c2f7b0471ca80adcaa632e';

/// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。

final class CanvasSceneReferencesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Map<String, CanvasSceneReference>>,
          WorkRef
        > {
  CanvasSceneReferencesFamily._()
    : super(
        retry: null,
        name: r'canvasSceneReferencesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 一条整剧摘要流供所有场次节点共享；父级变化也使标题、位置与有效性刷新。

  CanvasSceneReferencesProvider call(WorkRef work) =>
      CanvasSceneReferencesProvider._(argument: work, from: this);

  @override
  String toString() => r'canvasSceneReferencesProvider';
}

/// AI 画布操作的广播点。
///
/// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
/// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
/// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
///
/// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
///
/// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
/// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
/// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。

@ProviderFor(CanvasAiActivityNotifier)
final canvasAiActivityProvider = CanvasAiActivityNotifierFamily._();

/// AI 画布操作的广播点。
///
/// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
/// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
/// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
///
/// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
///
/// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
/// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
/// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。
final class CanvasAiActivityNotifierProvider
    extends $NotifierProvider<CanvasAiActivityNotifier, CanvasAiActivity?> {
  /// AI 画布操作的广播点。
  ///
  /// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
  /// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
  /// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
  ///
  /// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
  ///
  /// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
  /// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
  /// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。
  CanvasAiActivityNotifierProvider._({
    required CanvasAiActivityNotifierFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasAiActivityProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasAiActivityNotifierHash();

  @override
  String toString() {
    return r'canvasAiActivityProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  CanvasAiActivityNotifier create() => CanvasAiActivityNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CanvasAiActivity? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CanvasAiActivity?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasAiActivityNotifierProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasAiActivityNotifierHash() =>
    r'71366cb81c1764b5755c975ad311bd224f624463';

/// AI 画布操作的广播点。
///
/// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
/// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
/// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
///
/// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
///
/// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
/// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
/// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。

final class CanvasAiActivityNotifierFamily extends $Family
    with
        $ClassFamilyOverride<
          CanvasAiActivityNotifier,
          CanvasAiActivity?,
          CanvasAiActivity?,
          CanvasAiActivity?,
          WorkRef
        > {
  CanvasAiActivityNotifierFamily._()
    : super(
        retry: null,
        name: r'canvasAiActivityProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// AI 画布操作的广播点。
  ///
  /// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
  /// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
  /// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
  ///
  /// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
  ///
  /// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
  /// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
  /// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。

  CanvasAiActivityNotifierProvider call(WorkRef work) =>
      CanvasAiActivityNotifierProvider._(argument: work, from: this);

  @override
  String toString() => r'canvasAiActivityProvider';
}

/// AI 画布操作的广播点。
///
/// canvas 工具写库成功后经注入的 reporter 回调打到这里,画布 UI 据此跟随镜头、
/// 渲染「AI 正在做什么」状态条。DB stream 只能告诉 UI「内容变了」,分不出
/// 是 AI 写的还是用户拖的,也没有语义标签 —— 这条通道补的正是这两点。
///
/// 编辑器宿主和画布页按作品订阅。离开作品后释放活动和节拍器。
///
/// state 只保留最新一条,供宿主做「新建/打开画布」这类导航;画布页的分镜导演
/// 走 [attachPacer] 直连 —— 批量处理同一帧连报多条时,watch state 只看得到最后
/// 一条,前面的 add_node 会丢,节点就绕过揭示直接冒出来。

abstract class _$CanvasAiActivityNotifier extends $Notifier<CanvasAiActivity?> {
  late final _$args = ref.$arg as WorkRef;
  WorkRef get work => _$args;

  CanvasAiActivity? build(WorkRef work);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<CanvasAiActivity?, CanvasAiActivity?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<CanvasAiActivity?, CanvasAiActivity?>,
              CanvasAiActivity?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(canvasContentStream)
final canvasContentStreamProvider = CanvasContentStreamFamily._();

final class CanvasContentStreamProvider
    extends
        $FunctionalProvider<
          AsyncValue<CanvasContent>,
          CanvasContent,
          Stream<CanvasContent>
        >
    with $FutureModifier<CanvasContent>, $StreamProvider<CanvasContent> {
  CanvasContentStreamProvider._({
    required CanvasContentStreamFamily super.from,
    required CanvasRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasContentStreamProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasContentStreamHash();

  @override
  String toString() {
    return r'canvasContentStreamProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<CanvasContent> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<CanvasContent> create(Ref ref) {
    final argument = this.argument as CanvasRef;
    return canvasContentStream(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasContentStreamProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasContentStreamHash() =>
    r'd471d980907105c2253aa4f2c5b4822993bf51c1';

final class CanvasContentStreamFamily extends $Family
    with $FunctionalFamilyOverride<Stream<CanvasContent>, CanvasRef> {
  CanvasContentStreamFamily._()
    : super(
        retry: null,
        name: r'canvasContentStreamProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CanvasContentStreamProvider call(CanvasRef target) =>
      CanvasContentStreamProvider._(argument: target, from: this);

  @override
  String toString() => r'canvasContentStreamProvider';
}

@ProviderFor(canvasEntry)
final canvasEntryProvider = CanvasEntryFamily._();

final class CanvasEntryProvider
    extends
        $FunctionalProvider<
          AsyncValue<CanvasEntry?>,
          CanvasEntry?,
          Stream<CanvasEntry?>
        >
    with $FutureModifier<CanvasEntry?>, $StreamProvider<CanvasEntry?> {
  CanvasEntryProvider._({
    required CanvasEntryFamily super.from,
    required CanvasRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasEntryProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasEntryHash();

  @override
  String toString() {
    return r'canvasEntryProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<CanvasEntry?> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<CanvasEntry?> create(Ref ref) {
    final argument = this.argument as CanvasRef;
    return canvasEntry(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasEntryProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasEntryHash() => r'716f610e368ad022f56eb323a8b85f60d5d00a12';

final class CanvasEntryFamily extends $Family
    with $FunctionalFamilyOverride<Stream<CanvasEntry?>, CanvasRef> {
  CanvasEntryFamily._()
    : super(
        retry: null,
        name: r'canvasEntryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CanvasEntryProvider call(CanvasRef target) =>
      CanvasEntryProvider._(argument: target, from: this);

  @override
  String toString() => r'canvasEntryProvider';
}

/// 场次及其父级变化时重新判断引用有效性。

@ProviderFor(canvasInvalidNodeIds)
final canvasInvalidNodeIdsProvider = CanvasInvalidNodeIdsFamily._();

/// 场次及其父级变化时重新判断引用有效性。

final class CanvasInvalidNodeIdsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Set<String>>,
          Set<String>,
          FutureOr<Set<String>>
        >
    with $FutureModifier<Set<String>>, $FutureProvider<Set<String>> {
  /// 场次及其父级变化时重新判断引用有效性。
  CanvasInvalidNodeIdsProvider._({
    required CanvasInvalidNodeIdsFamily super.from,
    required CanvasRef super.argument,
  }) : super(
         retry: null,
         name: r'canvasInvalidNodeIdsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$canvasInvalidNodeIdsHash();

  @override
  String toString() {
    return r'canvasInvalidNodeIdsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Set<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Set<String>> create(Ref ref) {
    final argument = this.argument as CanvasRef;
    return canvasInvalidNodeIds(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CanvasInvalidNodeIdsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$canvasInvalidNodeIdsHash() =>
    r'1a29576ca06affe7a8045c54d86a94ecdebee69a';

/// 场次及其父级变化时重新判断引用有效性。

final class CanvasInvalidNodeIdsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Set<String>>, CanvasRef> {
  CanvasInvalidNodeIdsFamily._()
    : super(
        retry: null,
        name: r'canvasInvalidNodeIdsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 场次及其父级变化时重新判断引用有效性。

  CanvasInvalidNodeIdsProvider call(CanvasRef target) =>
      CanvasInvalidNodeIdsProvider._(argument: target, from: this);

  @override
  String toString() => r'canvasInvalidNodeIdsProvider';
}
