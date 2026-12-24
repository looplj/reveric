// 职责: 验证拖拽原生初始化失败后能重试并缓存成功的实例。
// 关联文件:
//   third/super_native_extensions/lib/src/drag.dart
//   third/super_native_extensions/lib/src/drop.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondash_message_channel/irondash_message_channel.dart'
    show MockMessageChannelContext, MockMethodChannel;
import 'package:super_native_extensions/src/native/context.dart';
import 'package:super_native_extensions/src/drag.dart';
import 'package:super_native_extensions/src/drop.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final context = MockMessageChannelContext();
  setContextOverride(context);
  for (final (name, get) in [
    ('DropManager', DropContext.instance),
    ('DragManager', DragContext.instance),
  ]) {
    test('$name retries newContext and shares a successful context', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.irondash.engine_context'),
            (_) async => 7,
          );
      var attempts = 0;
      context.registerMockMethodCallHandler(name, (call) async {
        expect(call.method, 'newContext');
        if (++attempts == 1) {
          throw PlatformException(
            code: 'engineContextError',
            message: 'invalid thread',
          );
        }
        return null;
      });
      await expectLater(get(), throwsA(isA<PlatformException>()));
      final retry = await get();
      expect(await get(), same(retry));
      expect(attempts, 2);
    });
  }
}
