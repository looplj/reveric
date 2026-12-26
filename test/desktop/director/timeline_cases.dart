// 职责: 验证时间轴真实指针移动、裁切、冲突拒绝和中断回滚。
// 关联文件:
//   lib/shared/widgets/director/timeline.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
import 'dart:io';
import 'dart:math' as math;
import 'package:reveric/shared/models/director/sampling.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/widgets/director/timeline.dart';
import 'harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());
  Future<(DirectorSession, Directory)> mount(WidgetTester tester) async {
    final root = Directory.systemTemp.createTempSync('director_timeline_');
    final doc = DirectorDocument.parse(
      File('test/fixtures/director/motion.director.json').readAsStringSync(),
    );
    final session = DirectorSession(
      doc.mutate((j) {
        j['camera_moves'] = [
          {
            'id': '60000000-0000-4000-8000-000000000001',
            'camera_id': j['cameras'][1]['id'],
            'kind': 'static',
            'start_frame': 0,
            'end_frame': 96,
          },
          {
            'id': '60000000-0000-4000-8000-000000000002',
            'camera_id': j['cameras'][1]['id'],
            'kind': 'pan_l',
            'start_frame': 96,
            'end_frame': 120,
          },
        ];
      }),
    );
    await tester.pumpWidget(
      directorTestApp(
        Align(
          alignment: Alignment.topCenter,
          child: DirectorTimeline(session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 新时间轴按对象分组，机位的运镜轨在机位轨之下，先滚进可视区。
    await tester.ensureVisible(
      find.byKey(ValueKey('segment-lane:${doc.cameras.last['id']}')),
    );
    await tester.pumpAndSettle();
    return (session, root);
  }

  Future<void> cleanup(
    WidgetTester tester,
    DirectorSession session,
    Directory root,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
    await tester.pumpAndSettle();
    root.deleteSync(recursive: true);
  }

  testWidgets(
    'thousand prop timeline builds only visible rows and keeps labels aligned while seeking',
    (tester) async {
      final document = DirectorDocument.blank('Large stage').mutate((j) {
        for (var i = 0; i < 1024; i++) {
          j['objects'].add({
            'id': '30000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
            'kind': 'prop',
            'name': 'Prop $i',
            'geometry_key': 'prop.cube.v1',
            'position': [i, 0, 0],
            'scale': [1, 1, 1],
            'rotation': [0, 0, 0, 1],
            'color': '#FFFFFF',
            'visible': true,
            'pose': 'none',
          });
        }
      });
      final session = DirectorSession(document);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        directorTestApp(
          Align(
            alignment: Alignment.topCenter,
            child: DirectorTimeline(session: session),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Prop 0'), findsOneWidget);
      expect(find.text('Prop 1000'), findsNothing);
      final lists = find.descendant(
        of: find.byType(DirectorTimeline),
        matching: find.byType(ListView),
      );
      final controller = tester.widget<ListView>(lists.first).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final lastId = document.objects.last['id'];
      final last = find.byKey(
        ValueKey('director-lane-label:$lastId:Prop 1023'),
      );
      final plot = find.byKey(ValueKey('clip-lane:$lastId'));
      expect(tester.getCenter(last).dy, tester.getCenter(plot).dy);
      session.play();
      for (var i = 0; i < 5; i++) {
        session.frame.tick(i * 3);
        await tester.pump();
      }
      session.seek(48);
      await tester.pump();
      expect(find.text('1023.0, 0.0, 0.0'), findsOneWidget);
      expect(find.text('Prop 0'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'long scenes keep readable visible labels and frame precision after zoom',
    (tester) async {
      final session = DirectorSession(
        DirectorDocument.blank(
          'Long take',
        ).mutate((j) => j['duration_frames'] = DirectorDocument.maxFrames),
      );
      addTearDown(session.dispose);
      await tester.pumpWidget(
        directorTestApp(
          Align(
            alignment: Alignment.topCenter,
            child: DirectorTimeline(session: session),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ruler = find.byKey(const ValueKey('director-time-ruler'));
      final slider = find.byKey(const ValueKey('director-timeline-zoom'));
      final initialWidth = tester.getSize(ruler).width;
      void labels() {
        final text = find.descendant(of: ruler, matching: find.byType(Text));
        expect(text.evaluate().length, inInclusiveRange(1, 20));
        for (var i = 1; i < text.evaluate().length; i++) {
          expect(
            tester.getTopRight(text.at(i - 1)).dx,
            lessThan(tester.getTopLeft(text.at(i)).dx),
          );
        }
      }

      labels();
      final origin = tester.getTopLeft(ruler);
      final slide = tester.widget<Slider>(slider);
      slide.onChanged!(slide.max);
      await tester.pumpAndSettle();
      final perFrame = tester.getSize(ruler).width / DirectorDocument.maxFrames;
      expect(perFrame, greaterThanOrEqualTo(10));
      labels();
      final gesture = await tester.startGesture(
        origin + Offset(3 * perFrame, 10),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveBy(Offset(perFrame * 4, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(session.range, (3, 7));
      session.history.execute((j) => j['duration_frames'] = 120);
      await tester.pumpAndSettle();
      expect(tester.getSize(ruler).width, lessThanOrEqualTo(initialWidth * 8));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('timeline displays height and all three rotation angles', (
    tester,
  ) async {
    final (s, root) = await mount(tester);
    final id = s.history.document.objects.first['id'];
    s.history.setValue(id, 'position', [1, 2, 3], 0);
    s.history.setValue(
      id,
      'rotation',
      eulerQuaternion([math.pi / 6, math.pi / 4, math.pi / 3]),
      0,
    );
    await tester.pumpAndSettle();
    expect(find.text('1.0, 2.0, 3.0'), findsOneWidget);
    expect(find.text('30°, 45°, 60°'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await cleanup(tester, s, root);
  });
  testWidgets(
    'resize then move camera segment snaps to whole frames and records each gesture once',
    (tester) async {
      final (s, root) = await mount(tester);
      final actor = s.history.document.cameras.last['id'],
          walk = s.history.document.moves.first['id'],
          wave = s.history.document.moves.last['id'];
      final scale =
          tester.getSize(find.byKey(ValueKey('segment-lane:$actor'))).width /
          120;
      final clip = find.byKey(ValueKey('clip:$walk'));
      var rect = tester.getRect(clip);
      var gesture = await tester.startGesture(
        Offset(rect.right - 3, rect.center.dy),
      );
      await gesture.moveBy(Offset(-24 * scale, 0));
      await tester.pump();
      expect(s.history.document.moves.first['end_frame'], 96);
      expect(s.history.visible.moves.first['end_frame'], 72);
      await gesture.up();
      await tester.pump();
      expect(s.history.document.moves.first['end_frame'], 72);
      expect(s.history.undoCount, 1);
      rect = tester.getRect(find.byKey(ValueKey('clip:$wave')));
      gesture = await tester.startGesture(rect.center);
      await gesture.moveBy(Offset(-23.7 * scale, 0));
      await gesture.up();
      await tester.pump();
      expect(s.history.document.moves.last['start_frame'], 72);
      expect(s.history.document.moves.last['end_frame'], 96);
      expect(s.history.undoCount, 2);
      s.history.undo();
      s.history.undo();
      expect(s.history.dirty, false);
      await cleanup(tester, s, root);
    },
  );
  testWidgets(
    'overlap is visible during drag and release leaves original unchanged',
    (tester) async {
      final (s, root) = await mount(tester);
      final before = s.history.document.businessContent,
          actor = s.history.document.cameras.last['id'],
          wave = s.history.document.moves.last['id'];
      final scale =
          tester.getSize(find.byKey(ValueKey('segment-lane:$actor'))).width /
          120;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('clip:$wave'))),
      );
      await gesture.moveBy(Offset(-12 * scale, 0));
      await tester.pump();
      expect(find.byKey(ValueKey('clip-invalid:$wave')), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(s.history.document.businessContent, before);
      expect(s.history.undoCount, 0);
      await cleanup(tester, s, root);
    },
  );
  testWidgets(
    'escape, pointer cancel, background, and pending fields prevent commit',
    (tester) async {
      final (s, root) = await mount(tester);
      final before = s.history.document.businessContent,
          id = s.history.document.moves.first['id'];
      for (final mode in ['escape', 'cancel', 'background']) {
        final rect = tester.getRect(find.byKey(ValueKey('clip:$id')));
        final gesture = await tester.startGesture(
          Offset(rect.right - 3, rect.center.dy),
        );
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump();
        if (mode == 'escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else if (mode == 'cancel') {
          await gesture.cancel();
        } else {
          s.background();
        }
        if (mode != 'cancel') {
          await gesture.up();
        }
        await tester.pump();
        expect(s.history.document.businessContent, before);
        expect(s.history.preview, isNull);
      }
      s.hasPendingInput = true;
      final rect = tester.getRect(find.byKey(ValueKey('clip:$id')));
      await tester.dragFrom(
        Offset(rect.right - 3, rect.center.dy),
        const Offset(-30, 0),
      );
      await tester.pump();
      expect(s.history.undoCount, 0);
      expect(s.error, 'apply_pending');
      await cleanup(tester, s, root);
    },
  );
  testWidgets('second pointer cancels rather than replacing the first drag', (
    tester,
  ) async {
    final (s, root) = await mount(tester);
    final before = s.history.document.businessContent,
        id = s.history.document.moves.first['id'];
    final rect = tester.getRect(find.byKey(ValueKey('clip:$id')));
    final first = await tester.startGesture(
      Offset(rect.right - 3, rect.center.dy),
      pointer: 11,
    );
    await first.moveBy(const Offset(-30, 0));
    await tester.pump();
    final second = await tester.startGesture(rect.center, pointer: 12);
    await tester.pump();
    await second.moveBy(const Offset(-45, 0));
    await second.up();
    await first.moveBy(const Offset(-20, 0));
    await first.up();
    await tester.pump();
    expect(s.history.document.businessContent, before);
    expect(s.history.preview, isNull);
    expect(s.history.undoCount, 0);
    await cleanup(tester, s, root);
  });
}
