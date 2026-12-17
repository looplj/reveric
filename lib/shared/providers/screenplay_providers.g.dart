// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'screenplay_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(screenplayRoot)
final screenplayRootProvider = ScreenplayRootFamily._();

final class ScreenplayRootProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayRow?>,
          ScreenplayRow?,
          Stream<ScreenplayRow?>
        >
    with $FutureModifier<ScreenplayRow?>, $StreamProvider<ScreenplayRow?> {
  ScreenplayRootProvider._({
    required ScreenplayRootFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplayRootProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayRootHash();

  @override
  String toString() {
    return r'screenplayRootProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<ScreenplayRow?> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ScreenplayRow?> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return screenplayRoot(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayRootProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayRootHash() => r'49840b33d85017f96a03bfb32bd6e0856e4f030d';

final class ScreenplayRootFamily extends $Family
    with $FunctionalFamilyOverride<Stream<ScreenplayRow?>, WorkRef> {
  ScreenplayRootFamily._()
    : super(
        retry: null,
        name: r'screenplayRootProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayRootProvider call(WorkRef work) =>
      ScreenplayRootProvider._(argument: work, from: this);

  @override
  String toString() => r'screenplayRootProvider';
}

@ProviderFor(screenplaySeasons)
final screenplaySeasonsProvider = ScreenplaySeasonsFamily._();

final class ScreenplaySeasonsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplaySeasonRow>>,
          List<ScreenplaySeasonRow>,
          Stream<List<ScreenplaySeasonRow>>
        >
    with
        $FutureModifier<List<ScreenplaySeasonRow>>,
        $StreamProvider<List<ScreenplaySeasonRow>> {
  ScreenplaySeasonsProvider._({
    required ScreenplaySeasonsFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplaySeasonsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplaySeasonsHash();

  @override
  String toString() {
    return r'screenplaySeasonsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplaySeasonRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplaySeasonRow>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplaySeasons(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplaySeasonsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplaySeasonsHash() => r'b046505a6fcb3f535799e76909b1a91a8fd30f65';

final class ScreenplaySeasonsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplaySeasonRow>>,
          (WorkRef, String)
        > {
  ScreenplaySeasonsFamily._()
    : super(
        retry: null,
        name: r'screenplaySeasonsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplaySeasonsProvider call(WorkRef work, String screenplayId) =>
      ScreenplaySeasonsProvider._(argument: (work, screenplayId), from: this);

  @override
  String toString() => r'screenplaySeasonsProvider';
}

@ProviderFor(screenplayEpisodes)
final screenplayEpisodesProvider = ScreenplayEpisodesFamily._();

final class ScreenplayEpisodesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayEpisodeRow>>,
          List<ScreenplayEpisodeRow>,
          Stream<List<ScreenplayEpisodeRow>>
        >
    with
        $FutureModifier<List<ScreenplayEpisodeRow>>,
        $StreamProvider<List<ScreenplayEpisodeRow>> {
  ScreenplayEpisodesProvider._({
    required ScreenplayEpisodesFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayEpisodesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayEpisodesHash();

  @override
  String toString() {
    return r'screenplayEpisodesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayEpisodeRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayEpisodeRow>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayEpisodes(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayEpisodesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayEpisodesHash() =>
    r'55281c12850b3ea9cb5b609c9c7cbfead10ac13f';

final class ScreenplayEpisodesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayEpisodeRow>>,
          (WorkRef, String)
        > {
  ScreenplayEpisodesFamily._()
    : super(
        retry: null,
        name: r'screenplayEpisodesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayEpisodesProvider call(WorkRef work, String seasonId) =>
      ScreenplayEpisodesProvider._(argument: (work, seasonId), from: this);

  @override
  String toString() => r'screenplayEpisodesProvider';
}

/// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。

@ProviderFor(screenplayEpisodesOfScreenplay)
final screenplayEpisodesOfScreenplayProvider =
    ScreenplayEpisodesOfScreenplayFamily._();

/// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。

final class ScreenplayEpisodesOfScreenplayProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayEpisodeRow>>,
          List<ScreenplayEpisodeRow>,
          Stream<List<ScreenplayEpisodeRow>>
        >
    with
        $FutureModifier<List<ScreenplayEpisodeRow>>,
        $StreamProvider<List<ScreenplayEpisodeRow>> {
  /// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。
  ScreenplayEpisodesOfScreenplayProvider._({
    required ScreenplayEpisodesOfScreenplayFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayEpisodesOfScreenplayProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayEpisodesOfScreenplayHash();

  @override
  String toString() {
    return r'screenplayEpisodesOfScreenplayProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayEpisodeRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayEpisodeRow>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayEpisodesOfScreenplay(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayEpisodesOfScreenplayProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayEpisodesOfScreenplayHash() =>
    r'14ee4d010b1b95e6d9cfedcd5a96e41180f7a132';

/// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。

final class ScreenplayEpisodesOfScreenplayFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayEpisodeRow>>,
          (WorkRef, String)
        > {
  ScreenplayEpisodesOfScreenplayFamily._()
    : super(
        retry: null,
        name: r'screenplayEpisodesOfScreenplayProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。

  ScreenplayEpisodesOfScreenplayProvider call(
    WorkRef work,
    String screenplayId,
  ) => ScreenplayEpisodesOfScreenplayProvider._(
    argument: (work, screenplayId),
    from: this,
  );

  @override
  String toString() => r'screenplayEpisodesOfScreenplayProvider';
}

@ProviderFor(screenplayEpisode)
final screenplayEpisodeProvider = ScreenplayEpisodeFamily._();

final class ScreenplayEpisodeProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayEpisodeRow?>,
          ScreenplayEpisodeRow?,
          Stream<ScreenplayEpisodeRow?>
        >
    with
        $FutureModifier<ScreenplayEpisodeRow?>,
        $StreamProvider<ScreenplayEpisodeRow?> {
  ScreenplayEpisodeProvider._({
    required ScreenplayEpisodeFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayEpisodeProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayEpisodeHash();

  @override
  String toString() {
    return r'screenplayEpisodeProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<ScreenplayEpisodeRow?> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ScreenplayEpisodeRow?> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayEpisode(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayEpisodeProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayEpisodeHash() => r'82dc8214dcafefbfb74f478dc20d91b2cbc12bac';

final class ScreenplayEpisodeFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<ScreenplayEpisodeRow?>,
          (WorkRef, String)
        > {
  ScreenplayEpisodeFamily._()
    : super(
        retry: null,
        name: r'screenplayEpisodeProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayEpisodeProvider call(WorkRef work, String episodeId) =>
      ScreenplayEpisodeProvider._(argument: (work, episodeId), from: this);

  @override
  String toString() => r'screenplayEpisodeProvider';
}

@ProviderFor(screenplayOverview)
final screenplayOverviewProvider = ScreenplayOverviewFamily._();

final class ScreenplayOverviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayOverview>,
          ScreenplayOverview,
          Stream<ScreenplayOverview>
        >
    with
        $FutureModifier<ScreenplayOverview>,
        $StreamProvider<ScreenplayOverview> {
  ScreenplayOverviewProvider._({
    required ScreenplayOverviewFamily super.from,
    required (WorkRef, String, {String? seasonId}) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayOverviewProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayOverviewHash();

  @override
  String toString() {
    return r'screenplayOverviewProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<ScreenplayOverview> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ScreenplayOverview> create(Ref ref) {
    final argument = this.argument as (WorkRef, String, {String? seasonId});
    return screenplayOverview(
      ref,
      argument.$1,
      argument.$2,
      seasonId: argument.seasonId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayOverviewProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayOverviewHash() =>
    r'b43ff7b6984a54898044bec06e866c1484bc7d08';

final class ScreenplayOverviewFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<ScreenplayOverview>,
          (WorkRef, String, {String? seasonId})
        > {
  ScreenplayOverviewFamily._()
    : super(
        retry: null,
        name: r'screenplayOverviewProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayOverviewProvider call(
    WorkRef work,
    String screenplayId, {
    String? seasonId,
  }) => ScreenplayOverviewProvider._(
    argument: (work, screenplayId, seasonId: seasonId),
    from: this,
  );

  @override
  String toString() => r'screenplayOverviewProvider';
}
