// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'screenplay_scene_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(screenplaySceneQueries)
final screenplaySceneQueriesProvider = ScreenplaySceneQueriesFamily._();

final class ScreenplaySceneQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplaySceneQueries>,
          ScreenplaySceneQueries,
          FutureOr<ScreenplaySceneQueries>
        >
    with
        $FutureModifier<ScreenplaySceneQueries>,
        $FutureProvider<ScreenplaySceneQueries> {
  ScreenplaySceneQueriesProvider._({
    required ScreenplaySceneQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplaySceneQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplaySceneQueriesHash();

  @override
  String toString() {
    return r'screenplaySceneQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ScreenplaySceneQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ScreenplaySceneQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return screenplaySceneQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplaySceneQueriesProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplaySceneQueriesHash() =>
    r'4b15d1bed7f0c3fe5c7fbc2f5d0a4fd65faf98a2';

final class ScreenplaySceneQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ScreenplaySceneQueries>, WorkRef> {
  ScreenplaySceneQueriesFamily._()
    : super(
        retry: null,
        name: r'screenplaySceneQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplaySceneQueriesProvider call(WorkRef work) =>
      ScreenplaySceneQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'screenplaySceneQueriesProvider';
}

@ProviderFor(screenplaySceneCommands)
final screenplaySceneCommandsProvider = ScreenplaySceneCommandsFamily._();

final class ScreenplaySceneCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplaySceneCommands>,
          ScreenplaySceneCommands,
          FutureOr<ScreenplaySceneCommands>
        >
    with
        $FutureModifier<ScreenplaySceneCommands>,
        $FutureProvider<ScreenplaySceneCommands> {
  ScreenplaySceneCommandsProvider._({
    required ScreenplaySceneCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplaySceneCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplaySceneCommandsHash();

  @override
  String toString() {
    return r'screenplaySceneCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ScreenplaySceneCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ScreenplaySceneCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return screenplaySceneCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplaySceneCommandsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplaySceneCommandsHash() =>
    r'194d0560ff65f61950c60142b2a117ec94e8fb58';

final class ScreenplaySceneCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ScreenplaySceneCommands>, WorkRef> {
  ScreenplaySceneCommandsFamily._()
    : super(
        retry: null,
        name: r'screenplaySceneCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplaySceneCommandsProvider call(WorkRef work) =>
      ScreenplaySceneCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'screenplaySceneCommandsProvider';
}

@ProviderFor(screenplayScenes)
final screenplayScenesProvider = ScreenplayScenesFamily._();

final class ScreenplayScenesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplaySceneSummary>>,
          List<ScreenplaySceneSummary>,
          Stream<List<ScreenplaySceneSummary>>
        >
    with
        $FutureModifier<List<ScreenplaySceneSummary>>,
        $StreamProvider<List<ScreenplaySceneSummary>> {
  ScreenplayScenesProvider._({
    required ScreenplayScenesFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayScenesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayScenesHash();

  @override
  String toString() {
    return r'screenplayScenesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplaySceneSummary>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplaySceneSummary>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayScenes(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayScenesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayScenesHash() => r'9a9860e9c31b3bf2ec6e0d3b2fac4f834fbee030';

final class ScreenplayScenesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplaySceneSummary>>,
          (WorkRef, String)
        > {
  ScreenplayScenesFamily._()
    : super(
        retry: null,
        name: r'screenplayScenesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayScenesProvider call(WorkRef work, String episodeId) =>
      ScreenplayScenesProvider._(argument: (work, episodeId), from: this);

  @override
  String toString() => r'screenplayScenesProvider';
}

@ProviderFor(screenplayScenesOfScreenplay)
final screenplayScenesOfScreenplayProvider =
    ScreenplayScenesOfScreenplayFamily._();

final class ScreenplayScenesOfScreenplayProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, List<ScreenplaySceneSummary>>>,
          Map<String, List<ScreenplaySceneSummary>>,
          Stream<Map<String, List<ScreenplaySceneSummary>>>
        >
    with
        $FutureModifier<Map<String, List<ScreenplaySceneSummary>>>,
        $StreamProvider<Map<String, List<ScreenplaySceneSummary>>> {
  ScreenplayScenesOfScreenplayProvider._({
    required ScreenplayScenesOfScreenplayFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayScenesOfScreenplayProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayScenesOfScreenplayHash();

  @override
  String toString() {
    return r'screenplayScenesOfScreenplayProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<Map<String, List<ScreenplaySceneSummary>>>
  $createElement($ProviderPointer pointer) => $StreamProviderElement(pointer);

  @override
  Stream<Map<String, List<ScreenplaySceneSummary>>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayScenesOfScreenplay(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayScenesOfScreenplayProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayScenesOfScreenplayHash() =>
    r'047878a212f243b474092d6129974e5b3e55fe07';

final class ScreenplayScenesOfScreenplayFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<Map<String, List<ScreenplaySceneSummary>>>,
          (WorkRef, String)
        > {
  ScreenplayScenesOfScreenplayFamily._()
    : super(
        retry: null,
        name: r'screenplayScenesOfScreenplayProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayScenesOfScreenplayProvider call(
    WorkRef work,
    String screenplayId,
  ) => ScreenplayScenesOfScreenplayProvider._(
    argument: (work, screenplayId),
    from: this,
  );

  @override
  String toString() => r'screenplayScenesOfScreenplayProvider';
}

@ProviderFor(screenplayAppearanceMatrix)
final screenplayAppearanceMatrixProvider = ScreenplayAppearanceMatrixFamily._();

final class ScreenplayAppearanceMatrixProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayAppearanceMatrixRow>>,
          List<ScreenplayAppearanceMatrixRow>,
          Stream<List<ScreenplayAppearanceMatrixRow>>
        >
    with
        $FutureModifier<List<ScreenplayAppearanceMatrixRow>>,
        $StreamProvider<List<ScreenplayAppearanceMatrixRow>> {
  ScreenplayAppearanceMatrixProvider._({
    required ScreenplayAppearanceMatrixFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayAppearanceMatrixProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayAppearanceMatrixHash();

  @override
  String toString() {
    return r'screenplayAppearanceMatrixProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayAppearanceMatrixRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayAppearanceMatrixRow>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayAppearanceMatrix(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayAppearanceMatrixProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayAppearanceMatrixHash() =>
    r'1663b4c2b51ae4f84c8b3867fcb3f08c0439b126';

final class ScreenplayAppearanceMatrixFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayAppearanceMatrixRow>>,
          (WorkRef, String)
        > {
  ScreenplayAppearanceMatrixFamily._()
    : super(
        retry: null,
        name: r'screenplayAppearanceMatrixProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayAppearanceMatrixProvider call(WorkRef work, String episodeId) =>
      ScreenplayAppearanceMatrixProvider._(
        argument: (work, episodeId),
        from: this,
      );

  @override
  String toString() => r'screenplayAppearanceMatrixProvider';
}

@ProviderFor(screenplaySceneElements)
final screenplaySceneElementsProvider = ScreenplaySceneElementsFamily._();

final class ScreenplaySceneElementsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ScreenplayElement>>,
          List<ScreenplayElement>,
          Stream<List<ScreenplayElement>>
        >
    with
        $FutureModifier<List<ScreenplayElement>>,
        $StreamProvider<List<ScreenplayElement>> {
  ScreenplaySceneElementsProvider._({
    required ScreenplaySceneElementsFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplaySceneElementsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplaySceneElementsHash();

  @override
  String toString() {
    return r'screenplaySceneElementsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ScreenplayElement>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ScreenplayElement>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplaySceneElements(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplaySceneElementsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplaySceneElementsHash() =>
    r'09bfa87eddfab88ea4c89d13f475ba00c549d930';

final class ScreenplaySceneElementsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ScreenplayElement>>,
          (WorkRef, String)
        > {
  ScreenplaySceneElementsFamily._()
    : super(
        retry: null,
        name: r'screenplaySceneElementsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplaySceneElementsProvider call(WorkRef work, String sceneId) =>
      ScreenplaySceneElementsProvider._(argument: (work, sceneId), from: this);

  @override
  String toString() => r'screenplaySceneElementsProvider';
}

@ProviderFor(screenplayEpisodeScriptPreview)
final screenplayEpisodeScriptPreviewProvider =
    ScreenplayEpisodeScriptPreviewFamily._();

final class ScreenplayEpisodeScriptPreviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<EpisodeScriptScenePreview>>,
          List<EpisodeScriptScenePreview>,
          Stream<List<EpisodeScriptScenePreview>>
        >
    with
        $FutureModifier<List<EpisodeScriptScenePreview>>,
        $StreamProvider<List<EpisodeScriptScenePreview>> {
  ScreenplayEpisodeScriptPreviewProvider._({
    required ScreenplayEpisodeScriptPreviewFamily super.from,
    required (WorkRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'screenplayEpisodeScriptPreviewProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayEpisodeScriptPreviewHash();

  @override
  String toString() {
    return r'screenplayEpisodeScriptPreviewProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<EpisodeScriptScenePreview>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<EpisodeScriptScenePreview>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String);
    return screenplayEpisodeScriptPreview(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayEpisodeScriptPreviewProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayEpisodeScriptPreviewHash() =>
    r'd332a3f2856fffa06de01ae44f7aa67a80499080';

final class ScreenplayEpisodeScriptPreviewFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<EpisodeScriptScenePreview>>,
          (WorkRef, String)
        > {
  ScreenplayEpisodeScriptPreviewFamily._()
    : super(
        retry: null,
        name: r'screenplayEpisodeScriptPreviewProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayEpisodeScriptPreviewProvider call(WorkRef work, String episodeId) =>
      ScreenplayEpisodeScriptPreviewProvider._(
        argument: (work, episodeId),
        from: this,
      );

  @override
  String toString() => r'screenplayEpisodeScriptPreviewProvider';
}

@ProviderFor(screenplayDocument)
final screenplayDocumentProvider = ScreenplayDocumentFamily._();

final class ScreenplayDocumentProvider
    extends
        $FunctionalProvider<
          AsyncValue<ScreenplayDocument>,
          ScreenplayDocument,
          Stream<ScreenplayDocument>
        >
    with
        $FutureModifier<ScreenplayDocument>,
        $StreamProvider<ScreenplayDocument> {
  ScreenplayDocumentProvider._({
    required ScreenplayDocumentFamily super.from,
    required EpisodeRef super.argument,
  }) : super(
         retry: null,
         name: r'screenplayDocumentProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$screenplayDocumentHash();

  @override
  String toString() {
    return r'screenplayDocumentProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<ScreenplayDocument> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ScreenplayDocument> create(Ref ref) {
    final argument = this.argument as EpisodeRef;
    return screenplayDocument(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ScreenplayDocumentProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$screenplayDocumentHash() =>
    r'02646ea1e9dc4e82c7d676856934cd17aea285f5';

final class ScreenplayDocumentFamily extends $Family
    with $FunctionalFamilyOverride<Stream<ScreenplayDocument>, EpisodeRef> {
  ScreenplayDocumentFamily._()
    : super(
        retry: null,
        name: r'screenplayDocumentProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ScreenplayDocumentProvider call(EpisodeRef episode) =>
      ScreenplayDocumentProvider._(argument: episode, from: this);

  @override
  String toString() => r'screenplayDocumentProvider';
}
