// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'novel_collection_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(novelCollectionQueries)
final novelCollectionQueriesProvider = NovelCollectionQueriesFamily._();

final class NovelCollectionQueriesProvider
    extends
        $FunctionalProvider<
          NovelCollectionQueries,
          NovelCollectionQueries,
          NovelCollectionQueries
        >
    with $Provider<NovelCollectionQueries> {
  NovelCollectionQueriesProvider._({
    required NovelCollectionQueriesFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelCollectionQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelCollectionQueriesHash();

  @override
  String toString() {
    return r'novelCollectionQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelCollectionQueries> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelCollectionQueries create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novelCollectionQueries(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelCollectionQueries value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelCollectionQueries>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelCollectionQueriesProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelCollectionQueriesHash() =>
    r'd88569a0cfeec60933bc7b3c8210af57afad6bea';

final class NovelCollectionQueriesFamily extends $Family
    with $FunctionalFamilyOverride<NovelCollectionQueries, SourceRef> {
  NovelCollectionQueriesFamily._()
    : super(
        retry: null,
        name: r'novelCollectionQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelCollectionQueriesProvider call(SourceRef source) =>
      NovelCollectionQueriesProvider._(argument: source, from: this);

  @override
  String toString() => r'novelCollectionQueriesProvider';
}

@ProviderFor(novelCollectionCommands)
final novelCollectionCommandsProvider = NovelCollectionCommandsFamily._();

final class NovelCollectionCommandsProvider
    extends
        $FunctionalProvider<
          NovelCollectionCommands,
          NovelCollectionCommands,
          NovelCollectionCommands
        >
    with $Provider<NovelCollectionCommands> {
  NovelCollectionCommandsProvider._({
    required NovelCollectionCommandsFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelCollectionCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelCollectionCommandsHash();

  @override
  String toString() {
    return r'novelCollectionCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelCollectionCommands> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelCollectionCommands create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novelCollectionCommands(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelCollectionCommands value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelCollectionCommands>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelCollectionCommandsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelCollectionCommandsHash() =>
    r'c9abadbd3332b13fde01e79e55bb53545448f4ee';

final class NovelCollectionCommandsFamily extends $Family
    with $FunctionalFamilyOverride<NovelCollectionCommands, SourceRef> {
  NovelCollectionCommandsFamily._()
    : super(
        retry: null,
        name: r'novelCollectionCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelCollectionCommandsProvider call(SourceRef source) =>
      NovelCollectionCommandsProvider._(argument: source, from: this);

  @override
  String toString() => r'novelCollectionCommandsProvider';
}

@ProviderFor(novelCollections)
final novelCollectionsProvider = NovelCollectionsFamily._();

final class NovelCollectionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<LibraryCollection>>,
          List<LibraryCollection>,
          Stream<List<LibraryCollection>>
        >
    with
        $FutureModifier<List<LibraryCollection>>,
        $StreamProvider<List<LibraryCollection>> {
  NovelCollectionsProvider._({
    required NovelCollectionsFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelCollectionsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelCollectionsHash();

  @override
  String toString() {
    return r'novelCollectionsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<LibraryCollection>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<LibraryCollection>> create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novelCollections(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is NovelCollectionsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelCollectionsHash() => r'12ea1dffc6e667603dc8c4762111e49a81afa496';

final class NovelCollectionsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<LibraryCollection>>, SourceRef> {
  NovelCollectionsFamily._()
    : super(
        retry: null,
        name: r'novelCollectionsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelCollectionsProvider call(SourceRef source) =>
      NovelCollectionsProvider._(argument: source, from: this);

  @override
  String toString() => r'novelCollectionsProvider';
}

/// [contentKind] 是作品区的类型筛选，null 表示全部类型。

@ProviderFor(collectionCounts)
final collectionCountsProvider = CollectionCountsFamily._();

/// [contentKind] 是作品区的类型筛选，null 表示全部类型。

final class CollectionCountsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, int?>>,
          Map<String, int?>,
          Stream<Map<String, int?>>
        >
    with
        $FutureModifier<Map<String, int?>>,
        $StreamProvider<Map<String, int?>> {
  /// [contentKind] 是作品区的类型筛选，null 表示全部类型。
  CollectionCountsProvider._({
    required CollectionCountsFamily super.from,
    required (SourceRef, String?) super.argument,
  }) : super(
         retry: null,
         name: r'collectionCountsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$collectionCountsHash();

  @override
  String toString() {
    return r'collectionCountsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<Map<String, int?>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<Map<String, int?>> create(Ref ref) {
    final argument = this.argument as (SourceRef, String?);
    return collectionCounts(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is CollectionCountsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$collectionCountsHash() => r'3bebb612354e8a428ff4ffd7d1f122b6d85fa9e8';

/// [contentKind] 是作品区的类型筛选，null 表示全部类型。

final class CollectionCountsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<Map<String, int?>>,
          (SourceRef, String?)
        > {
  CollectionCountsFamily._()
    : super(
        retry: null,
        name: r'collectionCountsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// [contentKind] 是作品区的类型筛选，null 表示全部类型。

  CollectionCountsProvider call(SourceRef source, String? contentKind) =>
      CollectionCountsProvider._(argument: (source, contentKind), from: this);

  @override
  String toString() => r'collectionCountsProvider';
}

@ProviderFor(collectionWorks)
final collectionWorksProvider = CollectionWorksFamily._();

final class CollectionWorksProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Novel>>,
          List<Novel>,
          Stream<List<Novel>>
        >
    with $FutureModifier<List<Novel>>, $StreamProvider<List<Novel>> {
  CollectionWorksProvider._({
    required CollectionWorksFamily super.from,
    required (SourceRef, String, String?) super.argument,
  }) : super(
         retry: null,
         name: r'collectionWorksProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$collectionWorksHash();

  @override
  String toString() {
    return r'collectionWorksProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<Novel>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<Novel>> create(Ref ref) {
    final argument = this.argument as (SourceRef, String, String?);
    return collectionWorks(ref, argument.$1, argument.$2, argument.$3);
  }

  @override
  bool operator ==(Object other) {
    return other is CollectionWorksProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$collectionWorksHash() => r'593980504efd1c4bf6c16fde2868bfef1eebd2c9';

final class CollectionWorksFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<Novel>>,
          (SourceRef, String, String?)
        > {
  CollectionWorksFamily._()
    : super(
        retry: null,
        name: r'collectionWorksProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CollectionWorksProvider call(
    SourceRef source,
    String id,
    String? contentKind,
  ) => CollectionWorksProvider._(
    argument: (source, id, contentKind),
    from: this,
  );

  @override
  String toString() => r'collectionWorksProvider';
}

@ProviderFor(collectionMemberships)
final collectionMembershipsProvider = CollectionMembershipsFamily._();

final class CollectionMembershipsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, Set<String>>>,
          Map<String, Set<String>>,
          Stream<Map<String, Set<String>>>
        >
    with
        $FutureModifier<Map<String, Set<String>>>,
        $StreamProvider<Map<String, Set<String>>> {
  CollectionMembershipsProvider._({
    required CollectionMembershipsFamily super.from,
    required (SourceRef, String) super.argument,
  }) : super(
         retry: null,
         name: r'collectionMembershipsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$collectionMembershipsHash();

  @override
  String toString() {
    return r'collectionMembershipsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<Map<String, Set<String>>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<Map<String, Set<String>>> create(Ref ref) {
    final argument = this.argument as (SourceRef, String);
    return collectionMemberships(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is CollectionMembershipsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$collectionMembershipsHash() =>
    r'9cddce4ff7b13110ccfed5533132e086a611a7c2';

final class CollectionMembershipsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<Map<String, Set<String>>>,
          (SourceRef, String)
        > {
  CollectionMembershipsFamily._()
    : super(
        retry: null,
        name: r'collectionMembershipsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CollectionMembershipsProvider call(SourceRef source, String workIdsKey) =>
      CollectionMembershipsProvider._(
        argument: (source, workIdsKey),
        from: this,
      );

  @override
  String toString() => r'collectionMembershipsProvider';
}

@ProviderFor(collectionOrderService)
final collectionOrderServiceProvider = CollectionOrderServiceFamily._();

final class CollectionOrderServiceProvider
    extends
        $FunctionalProvider<
          CollectionOrderService,
          CollectionOrderService,
          CollectionOrderService
        >
    with $Provider<CollectionOrderService> {
  CollectionOrderServiceProvider._({
    required CollectionOrderServiceFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'collectionOrderServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$collectionOrderServiceHash();

  @override
  String toString() {
    return r'collectionOrderServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<CollectionOrderService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  CollectionOrderService create(Ref ref) {
    final argument = this.argument as SourceRef;
    return collectionOrderService(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CollectionOrderService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CollectionOrderService>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CollectionOrderServiceProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$collectionOrderServiceHash() =>
    r'5f7295d6052e4282f41cdd1409dd94b49270221a';

final class CollectionOrderServiceFamily extends $Family
    with $FunctionalFamilyOverride<CollectionOrderService, SourceRef> {
  CollectionOrderServiceFamily._()
    : super(
        retry: null,
        name: r'collectionOrderServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CollectionOrderServiceProvider call(SourceRef source) =>
      CollectionOrderServiceProvider._(argument: source, from: this);

  @override
  String toString() => r'collectionOrderServiceProvider';
}

@ProviderFor(collectionOrder)
final collectionOrderProvider = CollectionOrderFamily._();

final class CollectionOrderProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>?>,
          List<String>?,
          Stream<List<String>?>
        >
    with $FutureModifier<List<String>?>, $StreamProvider<List<String>?> {
  CollectionOrderProvider._({
    required CollectionOrderFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'collectionOrderProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$collectionOrderHash();

  @override
  String toString() {
    return r'collectionOrderProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<String>?> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<String>?> create(Ref ref) {
    final argument = this.argument as SourceRef;
    return collectionOrder(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CollectionOrderProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$collectionOrderHash() => r'272261505ab1d997fc2fab6e870342257267d8a5';

final class CollectionOrderFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<String>?>, SourceRef> {
  CollectionOrderFamily._()
    : super(
        retry: null,
        name: r'collectionOrderProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CollectionOrderProvider call(SourceRef source) =>
      CollectionOrderProvider._(argument: source, from: this);

  @override
  String toString() => r'collectionOrderProvider';
}

@ProviderFor(orderedCollections)
final orderedCollectionsProvider = OrderedCollectionsFamily._();

final class OrderedCollectionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<LibraryCollection>>,
          List<LibraryCollection>,
          FutureOr<List<LibraryCollection>>
        >
    with
        $FutureModifier<List<LibraryCollection>>,
        $FutureProvider<List<LibraryCollection>> {
  OrderedCollectionsProvider._({
    required OrderedCollectionsFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'orderedCollectionsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$orderedCollectionsHash();

  @override
  String toString() {
    return r'orderedCollectionsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<LibraryCollection>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<LibraryCollection>> create(Ref ref) {
    final argument = this.argument as SourceRef;
    return orderedCollections(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is OrderedCollectionsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$orderedCollectionsHash() =>
    r'9ab41eeb3f9a76c45d66d2c4703f59a31527a313';

final class OrderedCollectionsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<LibraryCollection>>,
          SourceRef
        > {
  OrderedCollectionsFamily._()
    : super(
        retry: null,
        name: r'orderedCollectionsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  OrderedCollectionsProvider call(SourceRef source) =>
      OrderedCollectionsProvider._(argument: source, from: this);

  @override
  String toString() => r'orderedCollectionsProvider';
}
