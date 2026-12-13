// 职责: 验证 ComfyUI 工作流解析、输入覆盖、任务快照、远程协议和设置表单。
// 关联文件:
//   lib/shared/services/ai/comfy.dart
//   lib/shared/services/ai/comfy_graph.dart
//   lib/shared/widgets/settings/comfy_models.dart
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/type_converters.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_provider_config.dart';
import 'package:reveric/shared/models/comfy_workflow.dart';
import 'package:reveric/shared/models/provider_model.dart';
import 'package:reveric/shared/services/ai/comfy.dart';
import 'package:reveric/shared/services/ai/comfy_graph.dart';
import 'package:reveric/shared/services/ai/image/client.dart';
import 'package:reveric/shared/services/ai/image/comfy.dart';
import 'package:reveric/shared/widgets/settings/comfy_models.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import '../../../desktop/director/harness.dart';

const _id = '子目录/a b.json';
Map<String, dynamic> _image() => {
  '1': {
    'class_type': 'CLIPTextEncode',
    'inputs': {'text': 'bad'},
  },
  '2': {
    'class_type': 'CLIPTextEncode',
    'inputs': {'text': 'good'},
  },
  '3': {
    'class_type': 'EmptyLatentImage',
    'inputs': {'width': 512, 'height': 512},
  },
  '4': {
    'class_type': 'KSampler',
    'inputs': {
      'seed': 123,
      'positive': ['2', 0],
      'negative': ['1', 0],
      'latent_image': ['3', 0],
    },
  },
  '5': {
    'class_type': 'PreviewImage',
    'inputs': {
      'images': ['4', 0],
    },
  },
  '6': {
    'class_type': 'SaveImage',
    'inputs': {
      'images': ['4', 0],
    },
  },
};

AiProvider _provider(ComfyWorkflow model) =>
    aiProviderBuiltinById('openai')!.copyWith(
      id: 'local',
      type: 'comfyui',
      builtin: false,
      enabled: true,
      apiKey: '',
      baseUrl: 'http://localhost:8188/proxy/api/',
      imageModels: [_id],
      config: Value(AiProviderConfig(workflows: {_id: model})),
    );
http.Response _json(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());
  test(
    'positive is traced by edges, preserves negative and freezes per-task seeds',
    () {
      final raw = _image();
      final graph = ComfyGraph(raw, {});
      final model = graph.inferred;
      expect(model.bindings['prompt'], '2.text');
      expect(model.bindings['output'], '6');
      expect(model.seedValues('a'), isNot(model.seedValues('b')));
      final snapshot =
          jsonDecode(jsonEncode(freezeComfyDefaults(model.defaults, 'a')))
              as Map<String, dynamic>;
      final restored = ComfyWorkflow.fromJson(snapshot['comfyui']);
      final seeds = (snapshot['comfySeeds'] as Map).cast<String, int>();
      expect(seeds, restored.seedValues('a'));
      graph.apply(
        restored,
        seeds,
        prompt: 'scene',
        ratio: '16:9',
        resolution: '1K',
      );
      expect(graph.nodes['2']!['inputs']['text'], 'scene');
      expect(raw['2']['inputs']['text'], 'good');
      expect(graph.nodes['1']!['inputs']['text'], 'bad');
      expect(graph.nodes['4']!['inputs']['seed'], seeds['4.seed']);
      expect(graph.nodes['3']!['inputs'], {'width': 1024, 'height': 576});
      expect(model.configure({}, mode: 'original').seedValues('a'), isEmpty);
      final manual = model.configure(
        {'output': '5', 'prompt': ''},
        mode: 'fixed',
        seed: 42,
      );
      expect(manual.seedValues('b'), {'4.seed': 42});
      final provider = _provider(manual);
      const converter = AiProviderConfigConverter();
      final config = converter.fromSql(
        converter.toSql(provider.providerConfig),
      );
      expect(config, provider.config);
      expect(config.workflows[_id]!.bindings.containsKey('prompt'), isFalse);
      expect(provider.enableValidationMessage, isNull);
      expect(resolveImageModel(provider, _id), isNotNull);
      expect(resolveVideoModel(provider, _id), isNull);
      expect(ComfyGraph(_image()..remove('5'), {}).accepts(manual), isFalse);
    },
  );

  test(
    'SaveVideo canvas expands only active V3 options and keeps widget order',
    () {
      List<dynamic> combo(String key, Map<String, dynamic> fields) => [
        'COMFY_DYNAMICCOMBO_V3',
        {
          'options': [
            {
              'key': 'unused',
              'inputs': {
                'required': {
                  'ignore': ['STRING'],
                },
              },
            },
            {
              'key': key,
              'inputs': {'required': fields},
            },
          ],
        },
      ];
      final info = <String, dynamic>{
        'SaveVideo': {
          'input': {
            'required': {
              'filename_prefix': ['STRING'],
              'format': combo('mp4', {
                'codec': combo('h264', {
                  'encoding': combo('re-encode', {
                    'crf': ['FLOAT'],
                  }),
                }),
              }),
            },
            'optional': {
              'codec': [
                'COMFY_DYNAMICCOMBO_V3',
                {'hidden': true},
              ],
              'keep': ['BOOLEAN'],
            },
          },
        },
      };
      final expected = {
        'filename_prefix': 'verify',
        'format': 'mp4',
        'format.codec': 'h264',
        'format.codec.encoding': 're-encode',
        'format.codec.encoding.crf': 19.0,
        'keep': true,
      };
      for (final values in <Object>[expected.values.toList(), expected]) {
        final graph = ComfyGraph({
          'nodes': [
            {'id': 1, 'type': 'SaveVideo', 'widgets_values': values},
          ],
          'links': [],
        }, info);
        expect(graph.nodes['1']!['inputs'], expected);
      }
    },
  );

  test(
    'saved canvas uses schema order, fixed seed, selected App Mode output and input',
    () {
      final canvas = <String, dynamic>{
        'nodes': [
          {
            'id': 2,
            'type': 'Text',
            'widgets_values': ['first'],
          },
          {
            'id': 3,
            'type': 'Text',
            'widgets_values': ['second'],
          },
          {
            'id': 4,
            'type': 'KSampler',
            'widgets_values': [55, 'fixed', 26, 7.5],
            'inputs': [
              {'name': 'positive', 'link': 12},
              {'name': 'other', 'link': 13},
            ],
          },
          {
            'id': 5,
            'type': 'SaveImage',
            'inputs': [
              {'name': 'images', 'link': 14},
            ],
          },
          {
            'id': 6,
            'type': 'SaveVideo',
            'inputs': [
              {'name': 'video', 'link': 15},
            ],
          },
        ],
        'links': [
          [12, 2, 0, 4, 0, 'STRING'],
          [13, 3, 0, 4, 1, 'STRING'],
          [14, 4, 0, 5, 0, 'IMAGE'],
          [15, 4, 0, 6, 0, 'VIDEO'],
        ],
        'extra': {
          'linearData': {
            'inputs': [
              ['3', 'text'],
            ],
            'outputs': [5],
          },
        },
      };
      final info = <String, dynamic>{
        'Text': {
          'input': {
            'required': {
              'text': ['STRING'],
            },
          },
        },
        'KSampler': {
          'input': {
            'required': {
              'cfg': ['FLOAT'],
              'steps': ['INT'],
              'seed': ['INT'],
              'positive': ['CONDITIONING'],
            },
          },
          'input_order': {
            'required': ['positive', 'seed', 'steps', 'cfg'],
          },
        },
        'SaveImage': {},
        'SaveVideo': {},
      };
      final graph = ComfyGraph(canvas, info);
      expect(graph.inferred.video, isFalse);
      expect(graph.inferred.seeds, isEmpty);
      expect(graph.inferred.bindings['prompt'], '3.text');
      expect(graph.nodes['4']!['inputs']['cfg'], 7.5);
      expect(graph.nodes['4']!['inputs']['positive'], ['2', 0]);
      expect(() => ComfyGraph(canvas, {}), throwsFormatException);
    },
  );

  test(
    'image discovery, encoded paths, queue, restart and authenticated output use one prompt',
    () async {
      final model = ComfyGraph(_image(), {}).inferred;
      final provider = _provider(model).copyWith(apiKey: 'proxy-key');
      var posts = 0, histories = 0;
      final mock = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer proxy-key');
        final path = request.url.pathSegments;
        expect(path.take(2), ['proxy', 'api']);
        switch (path[2]) {
          case 'userdata':
            if (path.length == 3) {
              expect(request.url.queryParameters['dir'], 'workflows');
              return _json([_id, 'other.txt']);
            }
            expect(path.last, 'workflows/$_id');
            return _json(_image());
          case 'object_info':
            return _json({});
          case 'prompt':
            posts++;
            expect(
              jsonDecode(request.body)['prompt']['2']['inputs']['text'],
              'hello',
            );
            return _json({'prompt_id': 'job'});
          case 'history':
            if (histories++ == 0) {
              return _json({});
            }
            return _json({
              'job': {
                'outputs': {
                  '5': {
                    'images': [
                      {'filename': 'preview.png'},
                    ],
                  },
                  '6': {
                    'images': [
                      {'filename': 'done.png', 'subfolder': 'folder'},
                    ],
                  },
                },
              },
            });
          case 'queue':
            return _json({
              'queue_pending': [
                [0, 'job'],
              ],
              'queue_running': [],
            });
          default:
            fail('Unexpected route');
        }
      });
      expect(await ComfyClient(provider, mock).list(), [_id]);
      final client = ComfyImageClient(provider);
      final context = ImageOutputContext(provider);
      final result =
          await http.runWithClient(
                () => client.submit(
                  SubmitImageInput(
                    prompt: 'hello',
                    modelId: _id,
                    defaults: model.defaults,
                  ),
                  context,
                ),
                () => mock,
              )
              as ProviderSubmitted;
      final resume = ProviderQueryInput(
        result.remoteTaskId,
        state: jsonDecode(jsonEncode(result.state)),
      );
      expect(
        (await client.query(resume, context) as ProviderPending).queued,
        isTrue,
      );
      final output =
          await ComfyClient(provider, mock).query(resume, video: false)
              as ProviderSucceeded;
      expect(
        (output.outputs.single as ProviderUrlOutput).url,
        contains('filename=done.png'),
      );
      expect(
        (output.outputs.single as ProviderUrlOutput).headers['Authorization'],
        'Bearer proxy-key',
      );
      expect(posts, 1);
      expect(jsonEncode(result.state), isNot(contains('proxy-key')));
      client.cancel();
    },
  );

  test(
    'shared conditioning outputs keep the positive input and skip fixed sampler seeds',
    () {
      final raw = _image();
      raw['3'] = {
        'class_type': 'WanImageToVideo',
        'inputs': {
          'positive': ['2', 0],
          'negative': ['1', 0],
          'length': 41,
          'width': 640,
          'height': 640,
        },
      };
      raw['4']['inputs'] = {
        'positive': ['3', 0],
        'negative': ['3', 1],
        'noise_seed': 11,
        'control_after_generate': 'fixed',
      };
      raw['6'] = {
        'class_type': 'VHS_VideoCombine',
        'inputs': {
          'images': ['4', 0],
          'frame_rate': 16,
          'generate_audio': true,
        },
      };
      final graph = ComfyGraph(raw, {});
      final w = graph.inferred;
      expect(w.bindings['prompt'], '2.text');
      expect(w.seeds, isEmpty);
      expect(w.videoDefaults.audio, isTrue);
      graph.apply(w, {}, prompt: 'new', seconds: 5, audio: false);
      expect(graph.nodes['3']!['inputs']['length'], 81);
      expect(graph.nodes['4']!['inputs']['noise_seed'], 11);
      expect(graph.nodes['6']!['inputs']['generate_audio'], isFalse);
      expect(graph.nodes['1']!['inputs']['text'], 'bad');
    },
  );

  test(
    'shared zeroed conditioning and tagged primitive inputs preserve graph edges',
    () {
      final raw = _image();
      raw['1'] = {
        'class_type': 'ConditioningZeroOut',
        'inputs': {
          'conditioning': ['2', 0],
        },
      };
      raw['7'] = {
        'class_type': 'PrimitiveStringMultiline',
        'inputs': {'value': 'old'},
        '_meta': {'title': '(Input:prompt)'},
      };
      raw['2']['inputs'] = {
        'text': ['7', 0],
      };
      raw['8'] = {
        'class_type': 'easy int',
        'inputs': {'value': 512},
        '_meta': {'title': r'$width.value'},
      };
      raw['9'] = {
        'class_type': 'easy int',
        'inputs': {'value': 512},
        '_meta': {'title': r'$height.value'},
      };
      raw['3']['inputs'] = {
        'width': ['8', 0],
        'height': ['9', 0],
      };
      final g = ComfyGraph(raw, {});
      g.apply(g.inferred, {}, prompt: 'new', size: '960x512');
      expect(g.nodes['7']!['inputs']['value'], 'new');
      expect(g.nodes['2']!['inputs']['text'], ['7', 0]);
      expect(g.nodes['8']!['inputs']['value'], 960);
      expect(g.nodes['3']!['inputs']['height'], ['9', 0]);
    },
  );

  test(
    'missing jobs become unknown after three consecutive misses without resubmission',
    () async {
      final provider = _provider(ComfyGraph(_image(), {}).inferred);
      final client = ComfyClient(
        provider,
        MockClient((r) async {
          expect(r.method, 'GET');
          return _json(
            r.url.path.endsWith('queue')
                ? {'queue_running': [], 'queue_pending': []}
                : {},
          );
        }),
      );
      Map<String, dynamic>? state = {
        'queryUrl': 'http://localhost:8188/proxy/api/history/job',
        'output': '6',
      };
      for (var i = 0; i < 2; i++) {
        final result = await client.query(
          ProviderQueryInput('job', state: state),
          video: false,
        );
        state = (result as ProviderPending).state;
        expect(state!['output'], '6');
      }
      expect(
        await client.query(
          ProviderQueryInput('job', state: state),
          video: false,
        ),
        isA<ProviderUnknown>(),
      );
    },
  );

  testWidgets(
    'changed workflows stop before submission and a lost receipt is never retried',
    (tester) async {
      await tester.pumpWidget(directorTestApp(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      final model = ComfyGraph(_image(), {}).inferred;
      final provider = _provider(model);
      final context = ImageOutputContext(provider);
      var changed = true;
      var posts = 0;
      final api = ComfyClient(
        provider,
        MockClient((req) async {
          if (req.method == 'POST') {
            posts++;
            throw http.ClientException('lost receipt');
          }
          if (req.url.path.endsWith('object_info')) {
            return _json({});
          }
          final graph = _image();
          if (changed) {
            graph.remove('6');
          }
          return _json(graph);
        }),
      );
      Future<ProviderSubmitted> run() async => api.queue(
        await api.prepare(
          model: _id,
          defaults: model.defaults,
          files: context.inputScope,
          references: {},
          prompt: 'demo',
          video: false,
        ),
      );
      await expectLater(
        run(),
        throwsA(
          isA<ProviderFailure>().having(
            (e) => e.code,
            'code',
            'configuration_required',
          ),
        ),
      );
      expect(posts, 0);
      changed = false;
      await expectLater(
        run(),
        throwsA(
          isA<ProviderFailure>().having(
            (e) => e.code,
            'code',
            'submission_unknown',
          ),
        ),
      );
      expect(posts, 1);
    },
  );

  testWidgets('edit and save a manual output on a narrow settings panel', (
    tester,
  ) async {
    final model = ComfyGraph(_image(), {}).inferred;
    var saved = _provider(model);
    final mock = MockClient(
      (req) async => _json(
        req.url.path.endsWith('userdata')
            ? [_id]
            : req.url.path.endsWith('object_info')
            ? {}
            : _image(),
      ),
    );
    await tester.pumpWidget(
      directorTestApp(
        SingleChildScrollView(
          child: SizedBox(
            width: 320,
            child: ComfyModels(
              provider: saved,
              save: (change) async {
                saved = change(saved);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await http.runWithClient(
      () => tester.tap(find.text('Read workflows')),
      () => mock,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final select = tester
        .widgetList<RevericSelect<String>>(find.byType(RevericSelect<String>))
        .firstWhere((s) => s.label == 'Final output');
    select.onChanged('5');
    await tester.pumpAndSettle();
    final prompt = tester
        .widgetList<RevericSelect<String>>(find.byType(RevericSelect<String>))
        .firstWhere((s) => s.label == 'Prompt');
    expect(prompt.value, '2.text');
    prompt.onChanged('1.text');
    await tester.pumpAndSettle();
    tester
        .widgetList<RevericSelect<String>>(find.byType(RevericSelect<String>))
        .firstWhere((s) => s.label == 'Prompt')
        .onChanged('2.text');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final workflow = saved.providerConfig.workflows[_id]!;
    expect(workflow.bindings['output'], '5');
    expect(workflow.overrides.containsKey('prompt'), isFalse);
    expect(workflow.bindings['prompt'], '2.text');
    expect(tester.takeException(), isNull);
  });
}
