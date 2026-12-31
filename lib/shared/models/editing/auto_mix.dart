// 职责: 保存对白、音乐的原素材响度和有声区间，留给剪辑时重新映射。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/auto_mix.dart

/// 区间是素材时间的左闭右开微秒数。分割、移动或变速无需再次分析媒体。
class MeasuredAudio {
  MeasuredAudio({
    required this.assetId,
    required this.lufs,
    required this.peakDbtp,
    required List<(int, int)> activeUs,
  }) : activeUs = List.unmodifiable(activeUs) {
    if (assetId.isEmpty || !lufs.isFinite || !peakDbtp.isFinite) {
      throw const FormatException('Invalid loudness measurement');
    }
    var last = 0;
    for (final (start, end) in activeUs) {
      if (start < last || end <= start) {
        throw const FormatException('Expected ordered, nonempty audio spans');
      }
      last = end;
    }
  }

  final String assetId;
  final double lufs;
  final double peakDbtp;
  final List<(int, int)> activeUs;

  Map<String, dynamic> toJson() => {
    'asset_id': assetId,
    'lufs': lufs,
    'peak_dbtp': peakDbtp,
    'active_us': [
      for (final (start, end) in activeUs) [start, end],
    ],
  };

  factory MeasuredAudio.fromJson(Map<String, dynamic> json) => MeasuredAudio(
    assetId: json['asset_id'] as String,
    lufs: (json['lufs'] as num).toDouble(),
    peakDbtp: (json['peak_dbtp'] as num).toDouble(),
    activeUs: [
      for (final span in json['active_us'] as List)
        switch (span) {
          [final int start, final int end] => (start, end),
          _ => throw const FormatException('Invalid audio span'),
        },
    ],
  );
}

class EditingAutoMix {
  EditingAutoMix({
    required this.targetLufs,
    required this.duckDb,
    required Iterable<MeasuredAudio> sources,
    required this.hasDialogue,
    Iterable<String> lockedTrackIds = const [],
  }) : lockedTrackIds = Set.unmodifiable(lockedTrackIds),
       sources = Map.unmodifiable({for (final s in sources) s.assetId: s}) {
    checkTargets(targetLufs, duckDb);
    if (this.sources.length != sources.length) {
      throw const FormatException('Duplicate audio measurement');
    }
  }

  final double targetLufs;
  final double duckDb;
  final Map<String, MeasuredAudio> sources;

  /// 只在应用时判断锁定，后续锁定/解锁不能改变已经听到的声音。
  final Set<String> lockedTrackIds;

  /// 分析时有可听的对白。后续变更由当前片段与静音状态决定是否避让。
  final bool hasDialogue;

  static void checkTargets(double targetLufs, double duckDb) {
    if (!(targetLufs >= -30 &&
        targetLufs <= -10 &&
        duckDb >= 0 &&
        duckDb <= 24)) {
      throw const FormatException(
        'target_lufs must be -30..-10 and duck_db 0..24',
      );
    }
  }

  EditingAutoMix retain(Set<String> ids) {
    if (ids.containsAll(sources.keys)) {
      return this;
    }
    return EditingAutoMix(
      targetLufs: targetLufs,
      duckDb: duckDb,
      sources: sources.values.where((s) => ids.contains(s.assetId)),
      hasDialogue: hasDialogue,
      lockedTrackIds: lockedTrackIds,
    );
  }

  Map<String, dynamic> toJson() => {
    'target_lufs': targetLufs,
    'duck_db': duckDb,
    'has_dialogue': hasDialogue,
    if (lockedTrackIds.isNotEmpty) 'locked_track_ids': lockedTrackIds.toList(),
    'sources': [for (final s in sources.values) s.toJson()],
  };

  factory EditingAutoMix.fromJson(Map<String, dynamic> json) => EditingAutoMix(
    targetLufs: (json['target_lufs'] as num).toDouble(),
    duckDb: (json['duck_db'] as num).toDouble(),
    hasDialogue: json['has_dialogue'] as bool,
    lockedTrackIds: (json['locked_track_ids'] as List? ?? const [])
        .cast<String>(),
    sources: (json['sources'] as List).map(
      (s) => MeasuredAudio.fromJson(s as Map<String, dynamic>),
    ),
  );
}
