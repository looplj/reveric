// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'novel_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(appDatabase)
final appDatabaseProvider = AppDatabaseProvider._();

final class AppDatabaseProvider
    extends $FunctionalProvider<AppDatabase, AppDatabase, AppDatabase>
    with $Provider<AppDatabase> {
  AppDatabaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appDatabaseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appDatabaseHash();

  @$internal
  @override
  $ProviderElement<AppDatabase> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppDatabase create(Ref ref) {
    return appDatabase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppDatabase value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppDatabase>(value),
    );
  }
}

String _$appDatabaseHash() => r'44154e51c3f3079ee293d8ad0ebd1e17cca871ed';

@ProviderFor(imageLibraryService)
final imageLibraryServiceProvider = ImageLibraryServiceProvider._();

final class ImageLibraryServiceProvider
    extends
        $FunctionalProvider<
          ImageLibraryService,
          ImageLibraryService,
          ImageLibraryService
        >
    with $Provider<ImageLibraryService> {
  ImageLibraryServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'imageLibraryServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$imageLibraryServiceHash();

  @$internal
  @override
  $ProviderElement<ImageLibraryService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ImageLibraryService create(Ref ref) {
    return imageLibraryService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ImageLibraryService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ImageLibraryService>(value),
    );
  }
}

String _$imageLibraryServiceHash() =>
    r'2e356b45a8729eb1985c04c3c1cbecd8edfc5daf';

@ProviderFor(imageAssets)
final imageAssetsProvider = ImageAssetsFamily._();

final class ImageAssetsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AssetRow>>,
          List<AssetRow>,
          Stream<List<AssetRow>>
        >
    with $FutureModifier<List<AssetRow>>, $StreamProvider<List<AssetRow>> {
  ImageAssetsProvider._({
    required ImageAssetsFamily super.from,
    required (String?, {String? purpose}) super.argument,
  }) : super(
         retry: null,
         name: r'imageAssetsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$imageAssetsHash();

  @override
  String toString() {
    return r'imageAssetsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<AssetRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<AssetRow>> create(Ref ref) {
    final argument = this.argument as (String?, {String? purpose});
    return imageAssets(ref, argument.$1, purpose: argument.purpose);
  }

  @override
  bool operator ==(Object other) {
    return other is ImageAssetsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$imageAssetsHash() => r'4070ad85da5c28a184996a9cbd828691a4d45c7b';

final class ImageAssetsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<AssetRow>>,
          (String?, {String? purpose})
        > {
  ImageAssetsFamily._()
    : super(
        retry: null,
        name: r'imageAssetsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ImageAssetsProvider call(String? novelId, {String? purpose}) =>
      ImageAssetsProvider._(argument: (novelId, purpose: purpose), from: this);

  @override
  String toString() => r'imageAssetsProvider';
}

@ProviderFor(imageBatches)
final imageBatchesProvider = ImageBatchesFamily._();

final class ImageBatchesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ImageBatchRow>>,
          List<ImageBatchRow>,
          Stream<List<ImageBatchRow>>
        >
    with
        $FutureModifier<List<ImageBatchRow>>,
        $StreamProvider<List<ImageBatchRow>> {
  ImageBatchesProvider._({
    required ImageBatchesFamily super.from,
    required (String?, {String? purpose}) super.argument,
  }) : super(
         retry: null,
         name: r'imageBatchesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$imageBatchesHash();

  @override
  String toString() {
    return r'imageBatchesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ImageBatchRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ImageBatchRow>> create(Ref ref) {
    final argument = this.argument as (String?, {String? purpose});
    return imageBatches(ref, argument.$1, purpose: argument.purpose);
  }

  @override
  bool operator ==(Object other) {
    return other is ImageBatchesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$imageBatchesHash() => r'c07a25f8a07a042e00f70247b72f7aed5f5d99ba';

final class ImageBatchesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ImageBatchRow>>,
          (String?, {String? purpose})
        > {
  ImageBatchesFamily._()
    : super(
        retry: null,
        name: r'imageBatchesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ImageBatchesProvider call(String? novelId, {String? purpose}) =>
      ImageBatchesProvider._(argument: (novelId, purpose: purpose), from: this);

  @override
  String toString() => r'imageBatchesProvider';
}

@ProviderFor(imageBatchSlots)
final imageBatchSlotsProvider = ImageBatchSlotsFamily._();

final class ImageBatchSlotsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ImageBatchSlotRow>>,
          List<ImageBatchSlotRow>,
          Stream<List<ImageBatchSlotRow>>
        >
    with
        $FutureModifier<List<ImageBatchSlotRow>>,
        $StreamProvider<List<ImageBatchSlotRow>> {
  ImageBatchSlotsProvider._({
    required ImageBatchSlotsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'imageBatchSlotsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$imageBatchSlotsHash();

  @override
  String toString() {
    return r'imageBatchSlotsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<ImageBatchSlotRow>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ImageBatchSlotRow>> create(Ref ref) {
    final argument = this.argument as String;
    return imageBatchSlots(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ImageBatchSlotsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$imageBatchSlotsHash() => r'37e0af69a948200b7a55e1d65f251a989fabe2c0';

final class ImageBatchSlotsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<ImageBatchSlotRow>>, String> {
  ImageBatchSlotsFamily._()
    : super(
        retry: null,
        name: r'imageBatchSlotsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ImageBatchSlotsProvider call(String batchId) =>
      ImageBatchSlotsProvider._(argument: batchId, from: this);

  @override
  String toString() => r'imageBatchSlotsProvider';
}

/// 作品读取的唯一装配点；测试和其他来源替换这一处。

@ProviderFor(novelQueries)
final novelQueriesProvider = NovelQueriesFamily._();

/// 作品读取的唯一装配点；测试和其他来源替换这一处。

final class NovelQueriesProvider
    extends $FunctionalProvider<NovelQueries, NovelQueries, NovelQueries>
    with $Provider<NovelQueries> {
  /// 作品读取的唯一装配点；测试和其他来源替换这一处。
  NovelQueriesProvider._({
    required NovelQueriesFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelQueriesHash();

  @override
  String toString() {
    return r'novelQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelQueries> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NovelQueries create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novelQueries(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelQueries value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelQueries>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelQueriesHash() => r'459077eaef4030bf1238c5a7b2548c879de04df8';

/// 作品读取的唯一装配点；测试和其他来源替换这一处。

final class NovelQueriesFamily extends $Family
    with $FunctionalFamilyOverride<NovelQueries, SourceRef> {
  NovelQueriesFamily._()
    : super(
        retry: null,
        name: r'novelQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 作品读取的唯一装配点；测试和其他来源替换这一处。

  NovelQueriesProvider call(SourceRef source) =>
      NovelQueriesProvider._(argument: source, from: this);

  @override
  String toString() => r'novelQueriesProvider';
}

@ProviderFor(novels)
final novelsProvider = NovelsFamily._();

final class NovelsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Novel>>,
          List<Novel>,
          Stream<List<Novel>>
        >
    with $FutureModifier<List<Novel>>, $StreamProvider<List<Novel>> {
  NovelsProvider._({
    required NovelsFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelsHash();

  @override
  String toString() {
    return r'novelsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<Novel>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<Novel>> create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novels(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is NovelsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelsHash() => r'efedfcacbca567679d246c129a78f9afa5bd96a5';

final class NovelsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<Novel>>, SourceRef> {
  NovelsFamily._()
    : super(
        retry: null,
        name: r'novelsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelsProvider call(SourceRef source) =>
      NovelsProvider._(argument: source, from: this);

  @override
  String toString() => r'novelsProvider';
}

/// 回收站中的作品。

@ProviderFor(deletedNovels)
final deletedNovelsProvider = DeletedNovelsProvider._();

/// 回收站中的作品。

final class DeletedNovelsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Novel>>,
          List<Novel>,
          Stream<List<Novel>>
        >
    with $FutureModifier<List<Novel>>, $StreamProvider<List<Novel>> {
  /// 回收站中的作品。
  DeletedNovelsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deletedNovelsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deletedNovelsHash();

  @$internal
  @override
  $StreamProviderElement<List<Novel>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<Novel>> create(Ref ref) {
    return deletedNovels(ref);
  }
}

String _$deletedNovelsHash() => r'430ba7c27e91cbebe8977551600907ab3ab48871';

@ProviderFor(novel)
final novelProvider = NovelFamily._();

final class NovelProvider
    extends $FunctionalProvider<AsyncValue<Novel?>, Novel?, Stream<Novel?>>
    with $FutureModifier<Novel?>, $StreamProvider<Novel?> {
  NovelProvider._({
    required NovelFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'novelProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelHash();

  @override
  String toString() {
    return r'novelProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<Novel?> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<Novel?> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return novel(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is NovelProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelHash() => r'c3b8297e8b3188948b92c9156ad5610d42464a90';

final class NovelFamily extends $Family
    with $FunctionalFamilyOverride<Stream<Novel?>, WorkRef> {
  NovelFamily._()
    : super(
        retry: null,
        name: r'novelProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelProvider call(WorkRef work) =>
      NovelProvider._(argument: work, from: this);

  @override
  String toString() => r'novelProvider';
}

/// 页面发起的作品写入入口；非本机来源只读，在这里直接拒绝。

@ProviderFor(novelCommands)
final novelCommandsProvider = NovelCommandsFamily._();

/// 页面发起的作品写入入口；非本机来源只读，在这里直接拒绝。

final class NovelCommandsProvider
    extends $FunctionalProvider<NovelCommands, NovelCommands, NovelCommands>
    with $Provider<NovelCommands> {
  /// 页面发起的作品写入入口；非本机来源只读，在这里直接拒绝。
  NovelCommandsProvider._({
    required NovelCommandsFamily super.from,
    required SourceRef super.argument,
  }) : super(
         retry: null,
         name: r'novelCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelCommandsHash();

  @override
  String toString() {
    return r'novelCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelCommands> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NovelCommands create(Ref ref) {
    final argument = this.argument as SourceRef;
    return novelCommands(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelCommands value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelCommands>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelCommandsHash() => r'994e4d9e0637a6fb597b64dd28aa3fe4b1971f1b';

/// 页面发起的作品写入入口；非本机来源只读，在这里直接拒绝。

final class NovelCommandsFamily extends $Family
    with $FunctionalFamilyOverride<NovelCommands, SourceRef> {
  NovelCommandsFamily._()
    : super(
        retry: null,
        name: r'novelCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 页面发起的作品写入入口；非本机来源只读，在这里直接拒绝。

  NovelCommandsProvider call(SourceRef source) =>
      NovelCommandsProvider._(argument: source, from: this);

  @override
  String toString() => r'novelCommandsProvider';
}

@ProviderFor(novelWriteService)
final novelWriteServiceProvider = NovelWriteServiceProvider._();

final class NovelWriteServiceProvider
    extends
        $FunctionalProvider<
          NovelWriteService,
          NovelWriteService,
          NovelWriteService
        >
    with $Provider<NovelWriteService> {
  NovelWriteServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'novelWriteServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$novelWriteServiceHash();

  @$internal
  @override
  $ProviderElement<NovelWriteService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelWriteService create(Ref ref) {
    return novelWriteService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelWriteService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelWriteService>(value),
    );
  }
}

String _$novelWriteServiceHash() => r'd74275a5ca2eb86314cde11d177d9e3a3d7fa7ad';

@ProviderFor(novelContentDatabase)
final novelContentDatabaseProvider = NovelContentDatabaseFamily._();

final class NovelContentDatabaseProvider
    extends
        $FunctionalProvider<
          NovelContentDatabase,
          NovelContentDatabase,
          NovelContentDatabase
        >
    with $Provider<NovelContentDatabase> {
  NovelContentDatabaseProvider._({
    required NovelContentDatabaseFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'novelContentDatabaseProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelContentDatabaseHash();

  @override
  String toString() {
    return r'novelContentDatabaseProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelContentDatabase> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelContentDatabase create(Ref ref) {
    final argument = this.argument as String;
    return novelContentDatabase(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelContentDatabase value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelContentDatabase>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelContentDatabaseProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelContentDatabaseHash() =>
    r'cdec070cd1c7a018e5de916499f94d1ef27f323b';

final class NovelContentDatabaseFamily extends $Family
    with $FunctionalFamilyOverride<NovelContentDatabase, String> {
  NovelContentDatabaseFamily._()
    : super(
        retry: null,
        name: r'novelContentDatabaseProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  NovelContentDatabaseProvider call(String databasePath) =>
      NovelContentDatabaseProvider._(argument: databasePath, from: this);

  @override
  String toString() => r'novelContentDatabaseProvider';
}

@ProviderFor(novelContentService)
final novelContentServiceProvider = NovelContentServiceFamily._();

final class NovelContentServiceProvider
    extends
        $FunctionalProvider<
          NovelContentService,
          NovelContentService,
          NovelContentService
        >
    with $Provider<NovelContentService> {
  NovelContentServiceProvider._({
    required NovelContentServiceFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'novelContentServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelContentServiceHash();

  @override
  String toString() {
    return r'novelContentServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelContentService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelContentService create(Ref ref) {
    final argument = this.argument as String;
    return novelContentService(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelContentService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelContentService>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelContentServiceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelContentServiceHash() =>
    r'9db6795b8a3d38035099309fe67081c66f375e09';

final class NovelContentServiceFamily extends $Family
    with $FunctionalFamilyOverride<NovelContentService, String> {
  NovelContentServiceFamily._()
    : super(
        retry: null,
        name: r'novelContentServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelContentServiceProvider call(String databasePath) =>
      NovelContentServiceProvider._(argument: databasePath, from: this);

  @override
  String toString() => r'novelContentServiceProvider';
}

@ProviderFor(novelExport)
final novelExportProvider = NovelExportFamily._();

final class NovelExportProvider
    extends
        $FunctionalProvider<
          NovelExportService,
          NovelExportService,
          NovelExportService
        >
    with $Provider<NovelExportService> {
  NovelExportProvider._({
    required NovelExportFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'novelExportProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelExportHash();

  @override
  String toString() {
    return r'novelExportProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<NovelExportService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NovelExportService create(Ref ref) {
    final argument = this.argument as String;
    return novelExport(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NovelExportService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NovelExportService>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelExportProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelExportHash() => r'7cde4f6243e182f0d20fa7a9b0353e214b683e5a';

final class NovelExportFamily extends $Family
    with $FunctionalFamilyOverride<NovelExportService, String> {
  NovelExportFamily._()
    : super(
        retry: null,
        name: r'novelExportProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  NovelExportProvider call(String databasePath) =>
      NovelExportProvider._(argument: databasePath, from: this);

  @override
  String toString() => r'novelExportProvider';
}

@ProviderFor(workingOverlayService)
final workingOverlayServiceProvider = WorkingOverlayServiceFamily._();

final class WorkingOverlayServiceProvider
    extends
        $FunctionalProvider<
          WorkingOverlayService,
          WorkingOverlayService,
          WorkingOverlayService
        >
    with $Provider<WorkingOverlayService> {
  WorkingOverlayServiceProvider._({
    required WorkingOverlayServiceFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workingOverlayServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workingOverlayServiceHash();

  @override
  String toString() {
    return r'workingOverlayServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<WorkingOverlayService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  WorkingOverlayService create(Ref ref) {
    final argument = this.argument as String;
    return workingOverlayService(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WorkingOverlayService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WorkingOverlayService>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is WorkingOverlayServiceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workingOverlayServiceHash() =>
    r'0527a38bff2e5ff8be2edf10a1fd0bb357b6e0ab';

final class WorkingOverlayServiceFamily extends $Family
    with $FunctionalFamilyOverride<WorkingOverlayService, String> {
  WorkingOverlayServiceFamily._()
    : super(
        retry: null,
        name: r'workingOverlayServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  WorkingOverlayServiceProvider call(String databasePath) =>
      WorkingOverlayServiceProvider._(argument: databasePath, from: this);

  @override
  String toString() => r'workingOverlayServiceProvider';
}

@ProviderFor(workingChangeQueries)
final workingChangeQueriesProvider = WorkingChangeQueriesFamily._();

final class WorkingChangeQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<WorkingChangeQueries>,
          WorkingChangeQueries,
          FutureOr<WorkingChangeQueries>
        >
    with
        $FutureModifier<WorkingChangeQueries>,
        $FutureProvider<WorkingChangeQueries> {
  WorkingChangeQueriesProvider._({
    required WorkingChangeQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'workingChangeQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workingChangeQueriesHash();

  @override
  String toString() {
    return r'workingChangeQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<WorkingChangeQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<WorkingChangeQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return workingChangeQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkingChangeQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workingChangeQueriesHash() =>
    r'bdfcb662c5f5cfe91b4fb9a43cdf5869796ac912';

final class WorkingChangeQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<WorkingChangeQueries>, WorkRef> {
  WorkingChangeQueriesFamily._()
    : super(
        retry: null,
        name: r'workingChangeQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  WorkingChangeQueriesProvider call(WorkRef work) =>
      WorkingChangeQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'workingChangeQueriesProvider';
}

@ProviderFor(workingChangeCommands)
final workingChangeCommandsProvider = WorkingChangeCommandsFamily._();

final class WorkingChangeCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<WorkingChangeCommands>,
          WorkingChangeCommands,
          FutureOr<WorkingChangeCommands>
        >
    with
        $FutureModifier<WorkingChangeCommands>,
        $FutureProvider<WorkingChangeCommands> {
  WorkingChangeCommandsProvider._({
    required WorkingChangeCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'workingChangeCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workingChangeCommandsHash();

  @override
  String toString() {
    return r'workingChangeCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<WorkingChangeCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<WorkingChangeCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return workingChangeCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkingChangeCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workingChangeCommandsHash() =>
    r'f06136a2870f43a674988016c6d765c92775c79d';

final class WorkingChangeCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<WorkingChangeCommands>, WorkRef> {
  WorkingChangeCommandsFamily._()
    : super(
        retry: null,
        name: r'workingChangeCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  WorkingChangeCommandsProvider call(WorkRef work) =>
      WorkingChangeCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'workingChangeCommandsProvider';
}

@ProviderFor(workingChanges)
final workingChangesProvider = WorkingChangesFamily._();

final class WorkingChangesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkingChange>>,
          List<WorkingChange>,
          Stream<List<WorkingChange>>
        >
    with
        $FutureModifier<List<WorkingChange>>,
        $StreamProvider<List<WorkingChange>> {
  WorkingChangesProvider._({
    required WorkingChangesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'workingChangesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workingChangesHash();

  @override
  String toString() {
    return r'workingChangesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<WorkingChange>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<WorkingChange>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return workingChanges(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkingChangesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workingChangesHash() => r'ff411a49992b7c5312c87e9c5ea5f9e994db9738';

final class WorkingChangesFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<WorkingChange>>, WorkRef> {
  WorkingChangesFamily._()
    : super(
        retry: null,
        name: r'workingChangesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  WorkingChangesProvider call(WorkRef work) =>
      WorkingChangesProvider._(argument: work, from: this);

  @override
  String toString() => r'workingChangesProvider';
}

@ProviderFor(sessionChanges)
final sessionChangesProvider = SessionChangesFamily._();

final class SessionChangesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkingChange>>,
          List<WorkingChange>,
          Stream<List<WorkingChange>>
        >
    with
        $FutureModifier<List<WorkingChange>>,
        $StreamProvider<List<WorkingChange>> {
  SessionChangesProvider._({
    required SessionChangesFamily super.from,
    required (WorkRef, String?) super.argument,
  }) : super(
         retry: null,
         name: r'sessionChangesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sessionChangesHash();

  @override
  String toString() {
    return r'sessionChangesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<WorkingChange>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<WorkingChange>> create(Ref ref) {
    final argument = this.argument as (WorkRef, String?);
    return sessionChanges(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is SessionChangesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sessionChangesHash() => r'672826c6628f8937781e05a3d3e757139b40b7a7';

final class SessionChangesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<WorkingChange>>,
          (WorkRef, String?)
        > {
  SessionChangesFamily._()
    : super(
        retry: null,
        name: r'sessionChangesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  SessionChangesProvider call(WorkRef work, String? sessionId) =>
      SessionChangesProvider._(argument: (work, sessionId), from: this);

  @override
  String toString() => r'sessionChangesProvider';
}

@ProviderFor(workingFieldReviews)
final workingFieldReviewsProvider = WorkingFieldReviewsFamily._();

final class WorkingFieldReviewsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkingFieldReview>>,
          List<WorkingFieldReview>,
          Stream<List<WorkingFieldReview>>
        >
    with
        $FutureModifier<List<WorkingFieldReview>>,
        $StreamProvider<List<WorkingFieldReview>> {
  WorkingFieldReviewsProvider._({
    required WorkingFieldReviewsFamily super.from,
    required (WorkRef, List<WorkingChange>) super.argument,
  }) : super(
         retry: null,
         name: r'workingFieldReviewsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workingFieldReviewsHash();

  @override
  String toString() {
    return r'workingFieldReviewsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<WorkingFieldReview>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<WorkingFieldReview>> create(Ref ref) {
    final argument = this.argument as (WorkRef, List<WorkingChange>);
    return workingFieldReviews(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkingFieldReviewsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workingFieldReviewsHash() =>
    r'0977ee016fb8d9829e4ee435c8b1051dffe05a5c';

final class WorkingFieldReviewsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<WorkingFieldReview>>,
          (WorkRef, List<WorkingChange>)
        > {
  WorkingFieldReviewsFamily._()
    : super(
        retry: null,
        name: r'workingFieldReviewsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  WorkingFieldReviewsProvider call(WorkRef work, List<WorkingChange> changes) =>
      WorkingFieldReviewsProvider._(argument: (work, changes), from: this);

  @override
  String toString() => r'workingFieldReviewsProvider';
}

@ProviderFor(changeHistoryQueries)
final changeHistoryQueriesProvider = ChangeHistoryQueriesFamily._();

final class ChangeHistoryQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<ChangeHistoryQueries>,
          ChangeHistoryQueries,
          FutureOr<ChangeHistoryQueries>
        >
    with
        $FutureModifier<ChangeHistoryQueries>,
        $FutureProvider<ChangeHistoryQueries> {
  ChangeHistoryQueriesProvider._({
    required ChangeHistoryQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'changeHistoryQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$changeHistoryQueriesHash();

  @override
  String toString() {
    return r'changeHistoryQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ChangeHistoryQueries> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ChangeHistoryQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return changeHistoryQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ChangeHistoryQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$changeHistoryQueriesHash() =>
    r'05d23759f0fb677861e9a8b9274b8b00675ceee6';

final class ChangeHistoryQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ChangeHistoryQueries>, WorkRef> {
  ChangeHistoryQueriesFamily._()
    : super(
        retry: null,
        name: r'changeHistoryQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ChangeHistoryQueriesProvider call(WorkRef work) =>
      ChangeHistoryQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'changeHistoryQueriesProvider';
}

@ProviderFor(changeHistoryCommands)
final changeHistoryCommandsProvider = ChangeHistoryCommandsFamily._();

final class ChangeHistoryCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ChangeHistoryCommands>,
          ChangeHistoryCommands,
          FutureOr<ChangeHistoryCommands>
        >
    with
        $FutureModifier<ChangeHistoryCommands>,
        $FutureProvider<ChangeHistoryCommands> {
  ChangeHistoryCommandsProvider._({
    required ChangeHistoryCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'changeHistoryCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$changeHistoryCommandsHash();

  @override
  String toString() {
    return r'changeHistoryCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ChangeHistoryCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ChangeHistoryCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return changeHistoryCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ChangeHistoryCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$changeHistoryCommandsHash() =>
    r'307385758f6883811f3517fdc83b1396eba4e4b8';

final class ChangeHistoryCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ChangeHistoryCommands>, WorkRef> {
  ChangeHistoryCommandsFamily._()
    : super(
        retry: null,
        name: r'changeHistoryCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ChangeHistoryCommandsProvider call(WorkRef work) =>
      ChangeHistoryCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'changeHistoryCommandsProvider';
}

@ProviderFor(changeCommits)
final changeCommitsProvider = ChangeCommitsFamily._();

final class ChangeCommitsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ChangeCommit>>,
          List<ChangeCommit>,
          Stream<List<ChangeCommit>>
        >
    with
        $FutureModifier<List<ChangeCommit>>,
        $StreamProvider<List<ChangeCommit>> {
  ChangeCommitsProvider._({
    required ChangeCommitsFamily super.from,
    required ({WorkRef work, int? limit}) super.argument,
  }) : super(
         retry: null,
         name: r'changeCommitsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$changeCommitsHash();

  @override
  String toString() {
    return r'changeCommitsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<ChangeCommit>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<ChangeCommit>> create(Ref ref) {
    final argument = this.argument as ({WorkRef work, int? limit});
    return changeCommits(ref, work: argument.work, limit: argument.limit);
  }

  @override
  bool operator ==(Object other) {
    return other is ChangeCommitsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$changeCommitsHash() => r'b70c8d221554f35ea70fddb1608bfde2770d032a';

final class ChangeCommitsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<ChangeCommit>>,
          ({WorkRef work, int? limit})
        > {
  ChangeCommitsFamily._()
    : super(
        retry: null,
        name: r'changeCommitsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ChangeCommitsProvider call({required WorkRef work, int? limit}) =>
      ChangeCommitsProvider._(argument: (work: work, limit: limit), from: this);

  @override
  String toString() => r'changeCommitsProvider';
}

@ProviderFor(changeCommitItems)
final changeCommitItemsProvider = ChangeCommitItemsFamily._();

final class ChangeCommitItemsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ChangeCommitItem>>,
          List<ChangeCommitItem>,
          FutureOr<List<ChangeCommitItem>>
        >
    with
        $FutureModifier<List<ChangeCommitItem>>,
        $FutureProvider<List<ChangeCommitItem>> {
  ChangeCommitItemsProvider._({
    required ChangeCommitItemsFamily super.from,
    required ({WorkRef work, String commitId}) super.argument,
  }) : super(
         retry: null,
         name: r'changeCommitItemsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$changeCommitItemsHash();

  @override
  String toString() {
    return r'changeCommitItemsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<List<ChangeCommitItem>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ChangeCommitItem>> create(Ref ref) {
    final argument = this.argument as ({WorkRef work, String commitId});
    return changeCommitItems(
      ref,
      work: argument.work,
      commitId: argument.commitId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChangeCommitItemsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$changeCommitItemsHash() => r'86f65aff760f674c7423d84a42c0f07a59e27a94';

final class ChangeCommitItemsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<ChangeCommitItem>>,
          ({WorkRef work, String commitId})
        > {
  ChangeCommitItemsFamily._()
    : super(
        retry: null,
        name: r'changeCommitItemsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ChangeCommitItemsProvider call({
    required WorkRef work,
    required String commitId,
  }) => ChangeCommitItemsProvider._(
    argument: (work: work, commitId: commitId),
    from: this,
  );

  @override
  String toString() => r'changeCommitItemsProvider';
}

@ProviderFor(changeCommitResourceItems)
final changeCommitResourceItemsProvider = ChangeCommitResourceItemsFamily._();

final class ChangeCommitResourceItemsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ChangeCommitItem>>,
          List<ChangeCommitItem>,
          FutureOr<List<ChangeCommitItem>>
        >
    with
        $FutureModifier<List<ChangeCommitItem>>,
        $FutureProvider<List<ChangeCommitItem>> {
  ChangeCommitResourceItemsProvider._({
    required ChangeCommitResourceItemsFamily super.from,
    required ({WorkRef work, String commitId, String resourceId})
    super.argument,
  }) : super(
         retry: null,
         name: r'changeCommitResourceItemsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$changeCommitResourceItemsHash();

  @override
  String toString() {
    return r'changeCommitResourceItemsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<List<ChangeCommitItem>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ChangeCommitItem>> create(Ref ref) {
    final argument =
        this.argument as ({WorkRef work, String commitId, String resourceId});
    return changeCommitResourceItems(
      ref,
      work: argument.work,
      commitId: argument.commitId,
      resourceId: argument.resourceId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChangeCommitResourceItemsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$changeCommitResourceItemsHash() =>
    r'170c42411a995a2188acf5ad07161da5fc06015e';

final class ChangeCommitResourceItemsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<ChangeCommitItem>>,
          ({WorkRef work, String commitId, String resourceId})
        > {
  ChangeCommitResourceItemsFamily._()
    : super(
        retry: null,
        name: r'changeCommitResourceItemsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ChangeCommitResourceItemsProvider call({
    required WorkRef work,
    required String commitId,
    required String resourceId,
  }) => ChangeCommitResourceItemsProvider._(
    argument: (work: work, commitId: commitId, resourceId: resourceId),
    from: this,
  );

  @override
  String toString() => r'changeCommitResourceItemsProvider';
}

@ProviderFor(resourceChangeHistory)
final resourceChangeHistoryProvider = ResourceChangeHistoryFamily._();

final class ResourceChangeHistoryProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ChangeCommitItem>>,
          List<ChangeCommitItem>,
          FutureOr<List<ChangeCommitItem>>
        >
    with
        $FutureModifier<List<ChangeCommitItem>>,
        $FutureProvider<List<ChangeCommitItem>> {
  ResourceChangeHistoryProvider._({
    required ResourceChangeHistoryFamily super.from,
    required ({WorkRef work, String resourcePath, int? limit}) super.argument,
  }) : super(
         retry: null,
         name: r'resourceChangeHistoryProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$resourceChangeHistoryHash();

  @override
  String toString() {
    return r'resourceChangeHistoryProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<List<ChangeCommitItem>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ChangeCommitItem>> create(Ref ref) {
    final argument =
        this.argument as ({WorkRef work, String resourcePath, int? limit});
    return resourceChangeHistory(
      ref,
      work: argument.work,
      resourcePath: argument.resourcePath,
      limit: argument.limit,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ResourceChangeHistoryProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$resourceChangeHistoryHash() =>
    r'5f10e6a2eb9adb9f3aec1aea839eceb9731f63de';

final class ResourceChangeHistoryFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<ChangeCommitItem>>,
          ({WorkRef work, String resourcePath, int? limit})
        > {
  ResourceChangeHistoryFamily._()
    : super(
        retry: null,
        name: r'resourceChangeHistoryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ResourceChangeHistoryProvider call({
    required WorkRef work,
    required String resourcePath,
    int? limit,
  }) => ResourceChangeHistoryProvider._(
    argument: (work: work, resourcePath: resourcePath, limit: limit),
    from: this,
  );

  @override
  String toString() => r'resourceChangeHistoryProvider';
}

@ProviderFor(resourceIdChangeHistory)
final resourceIdChangeHistoryProvider = ResourceIdChangeHistoryFamily._();

final class ResourceIdChangeHistoryProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ChangeCommitItem>>,
          List<ChangeCommitItem>,
          FutureOr<List<ChangeCommitItem>>
        >
    with
        $FutureModifier<List<ChangeCommitItem>>,
        $FutureProvider<List<ChangeCommitItem>> {
  ResourceIdChangeHistoryProvider._({
    required ResourceIdChangeHistoryFamily super.from,
    required ({WorkRef work, String resourceId, int? limit}) super.argument,
  }) : super(
         retry: null,
         name: r'resourceIdChangeHistoryProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$resourceIdChangeHistoryHash();

  @override
  String toString() {
    return r'resourceIdChangeHistoryProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<List<ChangeCommitItem>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ChangeCommitItem>> create(Ref ref) {
    final argument =
        this.argument as ({WorkRef work, String resourceId, int? limit});
    return resourceIdChangeHistory(
      ref,
      work: argument.work,
      resourceId: argument.resourceId,
      limit: argument.limit,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ResourceIdChangeHistoryProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$resourceIdChangeHistoryHash() =>
    r'cda1d96c22cb913390bb54f683911a706151be5d';

final class ResourceIdChangeHistoryFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<ChangeCommitItem>>,
          ({WorkRef work, String resourceId, int? limit})
        > {
  ResourceIdChangeHistoryFamily._()
    : super(
        retry: null,
        name: r'resourceIdChangeHistoryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ResourceIdChangeHistoryProvider call({
    required WorkRef work,
    required String resourceId,
    int? limit,
  }) => ResourceIdChangeHistoryProvider._(
    argument: (work: work, resourceId: resourceId, limit: limit),
    from: this,
  );

  @override
  String toString() => r'resourceIdChangeHistoryProvider';
}

@ProviderFor(aiSessionPersistenceService)
final aiSessionPersistenceServiceProvider =
    AiSessionPersistenceServiceFamily._();

final class AiSessionPersistenceServiceProvider
    extends
        $FunctionalProvider<
          AiSessionPersistenceService,
          AiSessionPersistenceService,
          AiSessionPersistenceService
        >
    with $Provider<AiSessionPersistenceService> {
  AiSessionPersistenceServiceProvider._({
    required AiSessionPersistenceServiceFamily super.from,
    required ({String novelId, String? databasePath}) super.argument,
  }) : super(
         retry: null,
         name: r'aiSessionPersistenceServiceProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$aiSessionPersistenceServiceHash();

  @override
  String toString() {
    return r'aiSessionPersistenceServiceProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<AiSessionPersistenceService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AiSessionPersistenceService create(Ref ref) {
    final argument = this.argument as ({String novelId, String? databasePath});
    return aiSessionPersistenceService(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AiSessionPersistenceService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AiSessionPersistenceService>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AiSessionPersistenceServiceProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$aiSessionPersistenceServiceHash() =>
    r'fb664400c95c251968a280474e3ecd7e8801270d';

final class AiSessionPersistenceServiceFamily extends $Family
    with
        $FunctionalFamilyOverride<
          AiSessionPersistenceService,
          ({String novelId, String? databasePath})
        > {
  AiSessionPersistenceServiceFamily._()
    : super(
        retry: null,
        name: r'aiSessionPersistenceServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  AiSessionPersistenceServiceProvider call({
    required String novelId,
    String? databasePath,
  }) => AiSessionPersistenceServiceProvider._(
    argument: (novelId: novelId, databasePath: databasePath),
    from: this,
  );

  @override
  String toString() => r'aiSessionPersistenceServiceProvider';
}

@ProviderFor(aiChatSessions)
final aiChatSessionsProvider = AiChatSessionsFamily._();

final class AiChatSessionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AiChatSession>>,
          List<AiChatSession>,
          Stream<List<AiChatSession>>
        >
    with
        $FutureModifier<List<AiChatSession>>,
        $StreamProvider<List<AiChatSession>> {
  AiChatSessionsProvider._({
    required AiChatSessionsFamily super.from,
    required ({String novelId, String? databasePath}) super.argument,
  }) : super(
         retry: null,
         name: r'aiChatSessionsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$aiChatSessionsHash();

  @override
  String toString() {
    return r'aiChatSessionsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<AiChatSession>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<AiChatSession>> create(Ref ref) {
    final argument = this.argument as ({String novelId, String? databasePath});
    return aiChatSessions(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AiChatSessionsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$aiChatSessionsHash() => r'de02f213dae98fc72515764f0955efacee22075f';

final class AiChatSessionsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<AiChatSession>>,
          ({String novelId, String? databasePath})
        > {
  AiChatSessionsFamily._()
    : super(
        retry: null,
        name: r'aiChatSessionsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  AiChatSessionsProvider call({
    required String novelId,
    String? databasePath,
  }) => AiChatSessionsProvider._(
    argument: (novelId: novelId, databasePath: databasePath),
    from: this,
  );

  @override
  String toString() => r'aiChatSessionsProvider';
}

/// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
///
/// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。

@ProviderFor(novelChatSessionCount)
final novelChatSessionCountProvider = NovelChatSessionCountFamily._();

/// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
///
/// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。

final class NovelChatSessionCountProvider
    extends $FunctionalProvider<AsyncValue<int>, int, Stream<int>>
    with $FutureModifier<int>, $StreamProvider<int> {
  /// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
  ///
  /// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。
  NovelChatSessionCountProvider._({
    required NovelChatSessionCountFamily super.from,
    required ({String novelId, String? databasePath}) super.argument,
  }) : super(
         retry: null,
         name: r'novelChatSessionCountProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$novelChatSessionCountHash();

  @override
  String toString() {
    return r'novelChatSessionCountProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<int> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<int> create(Ref ref) {
    final argument = this.argument as ({String novelId, String? databasePath});
    return novelChatSessionCount(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NovelChatSessionCountProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$novelChatSessionCountHash() =>
    r'935a8b8e3016950fcd4e1de82763a3fcba40f32f';

/// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
///
/// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。

final class NovelChatSessionCountFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<int>,
          ({String novelId, String? databasePath})
        > {
  NovelChatSessionCountFamily._()
    : super(
        retry: null,
        name: r'novelChatSessionCountProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
  ///
  /// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。

  NovelChatSessionCountProvider call({
    required String novelId,
    String? databasePath,
  }) => NovelChatSessionCountProvider._(
    argument: (novelId: novelId, databasePath: databasePath),
    from: this,
  );

  @override
  String toString() => r'novelChatSessionCountProvider';
}

@ProviderFor(aiChatSessionsPage)
final aiChatSessionsPageProvider = AiChatSessionsPageFamily._();

final class AiChatSessionsPageProvider
    extends
        $FunctionalProvider<
          AsyncValue<({bool hasMore, List<AiChatSession> sessions})>,
          ({bool hasMore, List<AiChatSession> sessions}),
          Stream<({bool hasMore, List<AiChatSession> sessions})>
        >
    with
        $FutureModifier<({bool hasMore, List<AiChatSession> sessions})>,
        $StreamProvider<({bool hasMore, List<AiChatSession> sessions})> {
  AiChatSessionsPageProvider._({
    required AiChatSessionsPageFamily super.from,
    required ({String novelId, String? databasePath, int limit}) super.argument,
  }) : super(
         retry: null,
         name: r'aiChatSessionsPageProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$aiChatSessionsPageHash();

  @override
  String toString() {
    return r'aiChatSessionsPageProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<({bool hasMore, List<AiChatSession> sessions})>
  $createElement($ProviderPointer pointer) => $StreamProviderElement(pointer);

  @override
  Stream<({bool hasMore, List<AiChatSession> sessions})> create(Ref ref) {
    final argument =
        this.argument as ({String novelId, String? databasePath, int limit});
    return aiChatSessionsPage(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
      limit: argument.limit,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AiChatSessionsPageProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$aiChatSessionsPageHash() =>
    r'28b232eb88f135010c19a04699c53de7d485fe79';

final class AiChatSessionsPageFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<({bool hasMore, List<AiChatSession> sessions})>,
          ({String novelId, String? databasePath, int limit})
        > {
  AiChatSessionsPageFamily._()
    : super(
        retry: null,
        name: r'aiChatSessionsPageProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  AiChatSessionsPageProvider call({
    required String novelId,
    String? databasePath,
    required int limit,
  }) => AiChatSessionsPageProvider._(
    argument: (novelId: novelId, databasePath: databasePath, limit: limit),
    from: this,
  );

  @override
  String toString() => r'aiChatSessionsPageProvider';
}

/// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
///
/// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
/// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。

@ProviderFor(activeChatSessionId)
final activeChatSessionIdProvider = ActiveChatSessionIdFamily._();

/// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
///
/// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
/// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。

final class ActiveChatSessionIdProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, Stream<String?>>
    with $FutureModifier<String?>, $StreamProvider<String?> {
  /// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
  ///
  /// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
  /// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。
  ActiveChatSessionIdProvider._({
    required ActiveChatSessionIdFamily super.from,
    required ({String novelId, String? databasePath}) super.argument,
  }) : super(
         retry: null,
         name: r'activeChatSessionIdProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$activeChatSessionIdHash();

  @override
  String toString() {
    return r'activeChatSessionIdProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<String?> create(Ref ref) {
    final argument = this.argument as ({String novelId, String? databasePath});
    return activeChatSessionId(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ActiveChatSessionIdProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$activeChatSessionIdHash() =>
    r'463a20356fe13638be07c14ce3997be4b66c3722';

/// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
///
/// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
/// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。

final class ActiveChatSessionIdFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<String?>,
          ({String novelId, String? databasePath})
        > {
  ActiveChatSessionIdFamily._()
    : super(
        retry: null,
        name: r'activeChatSessionIdProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
  ///
  /// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
  /// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。

  ActiveChatSessionIdProvider call({
    required String novelId,
    String? databasePath,
  }) => ActiveChatSessionIdProvider._(
    argument: (novelId: novelId, databasePath: databasePath),
    from: this,
  );

  @override
  String toString() => r'activeChatSessionIdProvider';
}

@ProviderFor(aiChatSessionsByMode)
final aiChatSessionsByModeProvider = AiChatSessionsByModeFamily._();

final class AiChatSessionsByModeProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AiChatSession>>,
          List<AiChatSession>,
          Stream<List<AiChatSession>>
        >
    with
        $FutureModifier<List<AiChatSession>>,
        $StreamProvider<List<AiChatSession>> {
  AiChatSessionsByModeProvider._({
    required AiChatSessionsByModeFamily super.from,
    required ({String novelId, String? databasePath, String mode})
    super.argument,
  }) : super(
         retry: null,
         name: r'aiChatSessionsByModeProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$aiChatSessionsByModeHash();

  @override
  String toString() {
    return r'aiChatSessionsByModeProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<AiChatSession>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<AiChatSession>> create(Ref ref) {
    final argument =
        this.argument as ({String novelId, String? databasePath, String mode});
    return aiChatSessionsByMode(
      ref,
      novelId: argument.novelId,
      databasePath: argument.databasePath,
      mode: argument.mode,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AiChatSessionsByModeProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$aiChatSessionsByModeHash() =>
    r'cf3dbbcab9368e06a025d4dac0489812a92534e9';

final class AiChatSessionsByModeFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<AiChatSession>>,
          ({String novelId, String? databasePath, String mode})
        > {
  AiChatSessionsByModeFamily._()
    : super(
        retry: null,
        name: r'aiChatSessionsByModeProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  AiChatSessionsByModeProvider call({
    required String novelId,
    String? databasePath,
    required String mode,
  }) => AiChatSessionsByModeProvider._(
    argument: (novelId: novelId, databasePath: databasePath, mode: mode),
    from: this,
  );

  @override
  String toString() => r'aiChatSessionsByModeProvider';
}

@ProviderFor(entityRelations)
final entityRelationsProvider = EntityRelationsFamily._();

final class EntityRelationsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<RelationSummary>>,
          List<RelationSummary>,
          Stream<List<RelationSummary>>
        >
    with
        $FutureModifier<List<RelationSummary>>,
        $StreamProvider<List<RelationSummary>> {
  EntityRelationsProvider._({
    required EntityRelationsFamily super.from,
    required ({
      WorkRef work,
      String entityType,
      String entityId,
      String? relationType,
    })
    super.argument,
  }) : super(
         retry: null,
         name: r'entityRelationsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$entityRelationsHash();

  @override
  String toString() {
    return r'entityRelationsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<RelationSummary>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<RelationSummary>> create(Ref ref) {
    final argument =
        this.argument
            as ({
              WorkRef work,
              String entityType,
              String entityId,
              String? relationType,
            });
    return entityRelations(
      ref,
      work: argument.work,
      entityType: argument.entityType,
      entityId: argument.entityId,
      relationType: argument.relationType,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is EntityRelationsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$entityRelationsHash() => r'bdd6e62423c612d030b5d7be93562275cdfc309a';

final class EntityRelationsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<RelationSummary>>,
          ({
            WorkRef work,
            String entityType,
            String entityId,
            String? relationType,
          })
        > {
  EntityRelationsFamily._()
    : super(
        retry: null,
        name: r'entityRelationsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  EntityRelationsProvider call({
    required WorkRef work,
    required String entityType,
    required String entityId,
    String? relationType,
  }) => EntityRelationsProvider._(
    argument: (
      work: work,
      entityType: entityType,
      entityId: entityId,
      relationType: relationType,
    ),
    from: this,
  );

  @override
  String toString() => r'entityRelationsProvider';
}
