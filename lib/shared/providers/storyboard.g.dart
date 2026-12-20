// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'storyboard.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。

@ProviderFor(storyboardService)
final storyboardServiceProvider = StoryboardServiceFamily._();

/// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。

final class StoryboardServiceProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoryboardService>,
          StoryboardService,
          FutureOr<StoryboardService>
        >
    with
        $FutureModifier<StoryboardService>,
        $FutureProvider<StoryboardService> {
  /// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。
  StoryboardServiceProvider._({
    required StoryboardServiceFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'storyboardServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storyboardServiceHash();

  @override
  String toString() {
    return r'storyboardServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<StoryboardService> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<StoryboardService> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return storyboardService(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is StoryboardServiceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storyboardServiceHash() => r'463e530dd07e865a56407cefc4c3755f10e352ca';

/// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。

final class StoryboardServiceFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<StoryboardService>, WorkRef> {
  StoryboardServiceFamily._()
    : super(
        retry: null,
        name: r'storyboardServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 本机制作画布和导出服务需要同一份片段服务，登记只按作品身份解析。

  StoryboardServiceProvider call(WorkRef work) =>
      StoryboardServiceProvider._(argument: work, from: this);

  @override
  String toString() => r'storyboardServiceProvider';
}

@ProviderFor(storyboardQueries)
final storyboardQueriesProvider = StoryboardQueriesFamily._();

final class StoryboardQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoryboardQueries>,
          StoryboardQueries,
          FutureOr<StoryboardQueries>
        >
    with
        $FutureModifier<StoryboardQueries>,
        $FutureProvider<StoryboardQueries> {
  StoryboardQueriesProvider._({
    required StoryboardQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'storyboardQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storyboardQueriesHash();

  @override
  String toString() {
    return r'storyboardQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<StoryboardQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<StoryboardQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return storyboardQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is StoryboardQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storyboardQueriesHash() => r'9912b6135c187277dd9fe11681566a90b3e0d40f';

final class StoryboardQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<StoryboardQueries>, WorkRef> {
  StoryboardQueriesFamily._()
    : super(
        retry: null,
        name: r'storyboardQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  StoryboardQueriesProvider call(WorkRef work) =>
      StoryboardQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'storyboardQueriesProvider';
}

@ProviderFor(storyboardCommands)
final storyboardCommandsProvider = StoryboardCommandsFamily._();

final class StoryboardCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoryboardCommands>,
          StoryboardCommands,
          FutureOr<StoryboardCommands>
        >
    with
        $FutureModifier<StoryboardCommands>,
        $FutureProvider<StoryboardCommands> {
  StoryboardCommandsProvider._({
    required StoryboardCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'storyboardCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storyboardCommandsHash();

  @override
  String toString() {
    return r'storyboardCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<StoryboardCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<StoryboardCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return storyboardCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is StoryboardCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storyboardCommandsHash() =>
    r'37ac7f5d0f5f0e76b025b248cc7ff7e763129de7';

final class StoryboardCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<StoryboardCommands>, WorkRef> {
  StoryboardCommandsFamily._()
    : super(
        retry: null,
        name: r'storyboardCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  StoryboardCommandsProvider call(WorkRef work) =>
      StoryboardCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'storyboardCommandsProvider';
}

@ProviderFor(storyboardShots)
final storyboardShotsProvider = StoryboardShotsFamily._();

final class StoryboardShotsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ProductionClipRow>>,
          List<ProductionClipRow>,
          Stream<List<ProductionClipRow>>
        >
    with
        $FutureModifier<List<ProductionClipRow>>,
        $StreamProvider<List<ProductionClipRow>> {
  StoryboardShotsProvider._({
    required StoryboardShotsFamily super.from,
    required EpisodeRef super.argument,
  }) : super(
         retry: null,
         name: r'storyboardShotsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storyboardShotsHash();

  @override
  String toString() {
    return r'storyboardShotsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<ProductionClipRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ProductionClipRow>> create(Ref ref) {
    final argument = this.argument as EpisodeRef;
    return storyboardShots(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is StoryboardShotsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storyboardShotsHash() => r'8d7e7cb5f8bb92c4a6133ce7159810bf8acbb72d';

final class StoryboardShotsFamily extends $Family
    with
        $FunctionalFamilyOverride<Stream<List<ProductionClipRow>>, EpisodeRef> {
  StoryboardShotsFamily._()
    : super(
        retry: null,
        name: r'storyboardShotsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  StoryboardShotsProvider call(EpisodeRef episode) =>
      StoryboardShotsProvider._(argument: episode, from: this);

  @override
  String toString() => r'storyboardShotsProvider';
}

@ProviderFor(productionClip)
final productionClipProvider = ProductionClipFamily._();

final class ProductionClipProvider
    extends
        $FunctionalProvider<
          AsyncValue<ProductionClipRow?>,
          ProductionClipRow?,
          Stream<ProductionClipRow?>
        >
    with
        $FutureModifier<ProductionClipRow?>,
        $StreamProvider<ProductionClipRow?> {
  ProductionClipProvider._({
    required ProductionClipFamily super.from,
    required ProductionClipRef super.argument,
  }) : super(
         retry: null,
         name: r'productionClipProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$productionClipHash();

  @override
  String toString() {
    return r'productionClipProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<ProductionClipRow?> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ProductionClipRow?> create(Ref ref) {
    final argument = this.argument as ProductionClipRef;
    return productionClip(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ProductionClipProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$productionClipHash() => r'16ba2834c35605df12ae78eeac5dc35018e9ffcd';

final class ProductionClipFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<ProductionClipRow?>,
          ProductionClipRef
        > {
  ProductionClipFamily._()
    : super(
        retry: null,
        name: r'productionClipProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ProductionClipProvider call(ProductionClipRef clip) =>
      ProductionClipProvider._(argument: clip, from: this);

  @override
  String toString() => r'productionClipProvider';
}
