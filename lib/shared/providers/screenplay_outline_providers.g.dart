// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'screenplay_outline_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(screenplayOutlineQueries)
final screenplayOutlineQueriesProvider = ScreenplayOutlineQueriesFamily._();

final class ScreenplayOutlineQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayOutlineQueries>,
          ScreenplayOutlineQueries,
          FutureOr<ScreenplayOutlineQueries>
        >
    with
        $FutureModifier<ScreenplayOutlineQueries>,
        $FutureProvider<ScreenplayOutlineQueries> {
  ScreenplayOutlineQueriesProvider._({
    required ScreenplayOutlineQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplayOutlineQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayOutlineQueriesHash();

  @override
  String toString() {
    return r'screenplayOutlineQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ScreenplayOutlineQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ScreenplayOutlineQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return screenplayOutlineQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayOutlineQueriesProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayOutlineQueriesHash() =>
    r'846ba1d35f211c941aca851f88157c4f323fe470';

final class ScreenplayOutlineQueriesFamily extends $Family
    with
        $FunctionalFamilyOverride<FutureOr<ScreenplayOutlineQueries>, WorkRef> {
  ScreenplayOutlineQueriesFamily._()
    : super(
        retry: null,
        name: r'screenplayOutlineQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayOutlineQueriesProvider call(WorkRef work) =>
      ScreenplayOutlineQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'screenplayOutlineQueriesProvider';
}

@ProviderFor(screenplayOutlineCommands)
final screenplayOutlineCommandsProvider = ScreenplayOutlineCommandsFamily._();

final class ScreenplayOutlineCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayOutlineCommands>,
          ScreenplayOutlineCommands,
          FutureOr<ScreenplayOutlineCommands>
        >
    with
        $FutureModifier<ScreenplayOutlineCommands>,
        $FutureProvider<ScreenplayOutlineCommands> {
  ScreenplayOutlineCommandsProvider._({
    required ScreenplayOutlineCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplayOutlineCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayOutlineCommandsHash();

  @override
  String toString() {
    return r'screenplayOutlineCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ScreenplayOutlineCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ScreenplayOutlineCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return screenplayOutlineCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayOutlineCommandsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayOutlineCommandsHash() =>
    r'37c6058e1f45929a15a8f612f574f931aa10abcc';

final class ScreenplayOutlineCommandsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<ScreenplayOutlineCommands>,
          WorkRef
        > {
  ScreenplayOutlineCommandsFamily._()
    : super(
        retry: null,
        name: r'screenplayOutlineCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayOutlineCommandsProvider call(WorkRef work) =>
      ScreenplayOutlineCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'screenplayOutlineCommandsProvider';
}

@ProviderFor(screenplayOutline)
final screenplayOutlineProvider = ScreenplayOutlineFamily._();

final class ScreenplayOutlineProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayOutlineEntry>>,
          List<ScreenplayOutlineEntry>,
          Stream<List<ScreenplayOutlineEntry>>
        >
    with
        $FutureModifier<List<ScreenplayOutlineEntry>>,
        $StreamProvider<List<ScreenplayOutlineEntry>> {
  ScreenplayOutlineProvider._({
    required ScreenplayOutlineFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayOutlineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayOutlineHash();

  @override
  String toString() {
    return r'screenplayOutlineProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayOutlineEntry>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayOutlineEntry>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayOutline(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayOutlineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayOutlineHash() => r'149c84b451f88e151b931211aa0512580f13a84a';

final class ScreenplayOutlineFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayOutlineEntry>>,
          (WorkRef, String)
        > {
  ScreenplayOutlineFamily._()
    : super(
        retry: null,
        name: r'screenplayOutlineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayOutlineProvider call(WorkRef work, String episodeId) =>
      ScreenplayOutlineProvider._(argument: (work, episodeId), from: this);

  @override
  String toString() => r'screenplayOutlineProvider';
}

@ProviderFor(screenplayBeats)
final screenplayBeatsProvider = ScreenplayBeatsFamily._();

final class ScreenplayBeatsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayBeatSummary>>,
          List<ScreenplayBeatSummary>,
          Stream<List<ScreenplayBeatSummary>>
        >
    with
        $FutureModifier<List<ScreenplayBeatSummary>>,
        $StreamProvider<List<ScreenplayBeatSummary>> {
  ScreenplayBeatsProvider._({
    required ScreenplayBeatsFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayBeatsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayBeatsHash();

  @override
  String toString() {
    return r'screenplayBeatsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayBeatSummary>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayBeatSummary>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayBeats(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayBeatsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayBeatsHash() => r'69f48cdecbd3e1d9ea5e46f5ce50e8685d885290';

final class ScreenplayBeatsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayBeatSummary>>,
          (WorkRef, String)
        > {
  ScreenplayBeatsFamily._()
    : super(
        retry: null,
        name: r'screenplayBeatsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayBeatsProvider call(WorkRef work, String episodeId) =>
      ScreenplayBeatsProvider._(argument: (work, episodeId), from: this);

  @override
  String toString() => r'screenplayBeatsProvider';
}
