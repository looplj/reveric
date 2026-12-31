// 职责: 验证子工程快照、版本跟随、源时长与循环保护。
// 关联文件:
//   lib/shared/services/editing/nesting.dart
//   lib/shared/models/editing/document.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/services/editing/nesting.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

EditingDocument timeline(String target, {bool follow = true}) =>
    EditingDocument.empty('16:9').copyWith(
      clips: [
        EditingClip(
          id: 'clip',
          trackId: 'V1',
          startFrame: 0,
          durationFrames: 24,
          origin: EditingOrigin(
            type: 'timeline',
            id: target,
            revision: 1,
            follow: follow,
          ),
          content: const EditingVideoContent(
            source: EditingSource(
              assetId: 'saved',
              mediaType: 'video',
              durationUs: 2000000,
              hasAudio: true,
            ),
            sourceInUs: 250000,
          ),
        ),
      ],
    )..validate();

class _Projects extends Fake implements EditingService {
  int reads = 0;
  EditingDocument child = timeline('fixed', follow: false);
  @override
  Future<VideoEditingRow> read(String editingId) async {
    reads++;
    final now = DateTime(2026);
    return VideoEditingRow(
      id: editingId,
      title: 'Intro',
      revision: 2,
      document: child,
      createdAt: now,
      updatedAt: now,
      deletedAt: now,
    );
  }

  int us = 2000000;
  @override
  Map<String, EditingSource> get timelineSnapshots => _Snapshots(us);
}

class _Snapshots extends Fake implements Map<String, EditingSource> {
  _Snapshots(this.duration);
  final int duration;
  @override
  EditingSource? operator [](Object? key) => EditingSource(
    assetId: 'latest',
    mediaType: 'video',
    durationUs: duration,
    hasAudio: true,
  );
}

void main() {
  test(
    'live snapshot ignores labels but separates output sizes and edits',
    () async {
      final projects = _Projects();
      Future<String?> digest(String resolution) async {
        final doc = await NestedTimelineOrchestrator(
          projects,
          MediaCancellation(),
          resolution: resolution,
        ).freeze(timeline('intro'));
        return doc.clips.single.origin!.digest;
      }

      final original = await digest('1080p');
      final child = projects.child;
      projects.child = child.copyWith(
        clips: [child.clips.single.copyWith(name: 'Renamed')],
        tracks: [for (final t in child.tracks) t.copyWith(name: 'Label')],
        markers: const [EditingMarker(frame: 4)],
      );
      expect(await digest('1080p'), original);
      expect(await digest('2160p'), isNot(original));
      projects.child = child.copyWith(
        clips: [child.clips.single.copyWith(durationFrames: 18)],
      );
      expect(await digest('1080p'), isNot(original));
    },
  );

  test(
    'follow refreshes once per dependency without changing parent clip placement',
    () async {
      final projects = _Projects();
      final original = timeline('intro');
      final doc = EditingDocument.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );
      final result = await NestedTimelineOrchestrator(
        projects,
        MediaCancellation(),
      ).freeze(doc);
      final clip = result.clips.single;
      expect(clip.origin!.revision, 2);
      expect(clip.origin!.follow, isFalse);
      expect(clip.media!.source.assetId, 'latest');
      expect(clip.media!.sourceInUs, 250000);
      expect(clip.durationFrames, 24);
      expect(clip.media!.source.hasAudio, isTrue);
      expect(original.clips.single.media!.source.assetId, 'saved');
      expect(
        await NestedTimelineOrchestrator(
          projects,
          MediaCancellation(),
        ).freeze(result),
        same(result),
      );
      expect(projects.reads, 1);
    },
  );

  test('shortened child never shifts or truncates its parent', () async {
    final projects = _Projects()..us = 1100000;
    await expectLater(
      NestedTimelineOrchestrator(
        projects,
        MediaCancellation(),
      ).freeze(timeline('intro')),
      throwsA(isA<EditingSourceProblem>()),
    );
  });

  test(
    'rejects direct and indirect cycles and follows only live dependencies',
    () async {
      await expectLater(
        checkTimelineLinks('root', timeline('root'), (_) async => null),
        throwsFormatException,
      );
      await expectLater(
        checkTimelineLinks(
          'root',
          timeline('child'),
          (_) async => timeline('root'),
        ),
        throwsFormatException,
      );
      await expectLater(
        checkTimelineLinks('root', timeline('missing'), (_) async => null),
        throwsA(isA<EditingSourceProblem>()),
      );
      await checkTimelineLinks(
        'root',
        timeline('missing', follow: false),
        (_) async => fail('fixed snapshot should not read live project'),
      );
      final projects = _Projects();
      final result =
          await NestedTimelineOrchestrator(
            projects,
            MediaCancellation(),
          ).insert(
            EditingDocument.empty('9:16', fps: 30),
            parentId: 'root',
            childId: 'intro',
            follow: false,
          );
      expect(result.mainClips.single.durationFrames, 60);
      expect(result.mainClips.single.origin!.follow, isFalse);
    },
  );
}
