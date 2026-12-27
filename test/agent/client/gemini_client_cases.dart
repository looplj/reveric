// 职责: GeminiClient 测试 — message 转换与流式 finish reason 映射
// 关联文件:
//   lib/shared/agent/client/gemini_client.dart

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:reveric/shared/agent/client.dart';
import 'package:reveric/shared/agent/agent_event.dart';
import 'package:reveric/shared/agent/round_assembler.dart';
import 'package:reveric/shared/services/ai/agent_message_mapping.dart';
import 'package:reveric/shared/agent/agent_config.dart';
import 'package:reveric/shared/agent/client/gemini_client.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';

GeminiClient _make({http.Client? httpClient}) => GeminiClient(
  apiKey: 'k',
  model: 'gemini-2.0-flash',
  httpClient: httpClient,
);

String _finishReasonStream(String finishReason) {
  return 'data: ${jsonEncode({
    'candidates': [
      {'finishReason': finishReason},
    ],
    'usageMetadata': {'promptTokenCount': 1, 'candidatesTokenCount': 2, 'totalTokenCount': 3},
  })}\n\n';
}

void main() {
  for (final (model, nested) in [
    ('gemini-2.5-flash', false),
    ('gemini-3.8-flash', true),
    ('gemini-4-carbon', true),
    ('gemini-helium', true),
  ]) {
    test('audio in user and tool messages for $model', () {
      const clip = AudioBlock(
        data: 'UklGRg==',
        mimeType: 'audio/wav',
        durationMs: 3000,
      );
      final input = GeminiClient(apiKey: 'test', model: model)
          .convertMessages([
            AgentMessage.user(
              id: 'u1',
              content: 'Compare',
              blocks: const [clip],
            ),
            AgentMessage.assistant(
              id: 'a1',
              content: '',
              blocks: const [
                ToolCallBlock(callId: 'c1', toolName: 'Run', arguments: {}),
              ],
            ),
            AgentMessage.user(
              id: 'r1',
              content: '',
              type: AgentMessageType.tool_result,
              blocks: const [
                ToolResultBlock(
                  toolCallId: 'c1',
                  toolName: 'Run',
                  content: [TextBlock('ok'), clip],
                ),
              ],
            ),
          ])
          .map((item) => item.toJson())
          .toList();
      const inline = {
        'inlineData': {'data': 'UklGRg==', 'mimeType': 'audio/wav'},
      };
      expect(input.first['parts'][1], inline);
      final parts = input.last['parts'] as List;
      final response = parts.first['functionResponse'] as Map;
      expect(response['id'], 'c1');
      expect(response['response'], {'output': 'ok'});
      if (nested) {
        expect(parts, hasLength(1));
        expect(response['parts'], [inline]);
      } else {
        expect(response.containsKey('parts'), isFalse);
        expect(parts.last, inline);
      }
    });
  }

  group('Gemini signature replay', () {
    const wireSignature = 'AP+A6QEC';
    for (final part in <Map<String, dynamic>>[
      {'text': '', 'thoughtSignature': wireSignature},
      {'text': '', 'thought': false, 'thoughtSignature': wireSignature},
      {'thoughtSignature': wireSignature},
      {'text': 'answer', 'thoughtSignature': wireSignature},
      {'text': 'reasoning', 'thought': true, 'thoughtSignature': wireSignature},
    ]) {
      for (final streaming in [true, false]) {
        test('replays signature stream=$streaming part=$part', () async {
          final payload = {
            'candidates': [
              {
                'content': {
                  'role': 'model',
                  'parts': [part],
                },
                'finishReason': 'STOP',
              },
            ],
          };
          Map<String, dynamic>? replayBody;
          var calls = 0;
          final client = _make(
            httpClient: MockClient((request) async {
              calls++;
              if (calls > 1) {
                replayBody = jsonDecode(request.body) as Map<String, dynamic>;
              }
              return http.Response(
                streaming
                    ? 'data: ${jsonEncode(payload)}\n\n'
                    : jsonEncode(payload),
                200,
                headers: {
                  'content-type': streaming
                      ? 'text/event-stream'
                      : 'application/json',
                },
              );
            }),
          );
          final input = [AgentMessage.user(id: 'u', content: 'hello')];
          late AgentRoundResult round;
          if (streaming) {
            final events = await assembleRound(
              client.chatStream(messages: input),
            ).toList();
            round = events.whereType<AgentRoundComplete>().single.result;
          } else {
            final response = await client.chat(messages: input);
            round = AgentRoundResult(
              text: response.text,
              thinking: response.thinking,
              thinkingSignature: response.signature,
              toolCalls: response.toolCalls,
            );
          }
          expect(round.thinking, part['thought'] == true ? part['text'] : '');
          expect(round.text, part['thought'] == true ? '' : part['text'] ?? '');
          expect(
            base64Encode(round.thinkingSignature!.codeUnits),
            wireSignature,
          );
          final stored = convertAgentMessageToAiMessage(
            AgentMessage.assistant(
              id: 'a',
              content: round.text,
              blocks: [
                ThinkingBlock(
                  round.thinking,
                  signature: round.thinkingSignature,
                ),
              ],
            ),
          );
          final next = [
            ...input,
            ...convertAiMessageToAgentMessagesForModel(stored),
            AgentMessage.user(id: 'u2', content: 'continue'),
          ];
          if (streaming) {
            await client.chatStream(messages: next).toList();
          } else {
            await client.chat(messages: next);
          }
          final contents = replayBody!['contents'] as List;
          final model = contents.cast<Map>().singleWhere(
            (c) => c['role'] == 'model',
          );
          final signed = (model['parts'] as List).cast<Map>().singleWhere(
            (p) => p.containsKey('thoughtSignature'),
          );
          expect(signed['thoughtSignature'], wireSignature);
          if (round.thinking.isEmpty) {
            expect(signed['text'], '');
            expect(signed.containsKey('thought'), isFalse);
          }
        });
      }
    }
  });

  for (final streaming in [false, true]) {
    for (final enabled in [false, true]) {
      test(
        'Gemini temperature opt-in enabled=$enabled stream=$streaming',
        () async {
          Map<String, dynamic>? body;
          final client = GeminiClient(
            apiKey: 'test',
            model: 'gemini-4-carbon',
            httpClient: MockClient((request) async {
              body = jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response(
                streaming
                    ? _finishReasonStream('STOP')
                    : '{"candidates":[{"finishReason":"STOP"}]}',
                200,
                headers: {
                  'content-type': streaming
                      ? 'text/event-stream'
                      : 'application/json',
                },
              );
            }),
          );
          final messages = [AgentMessage.user(id: 'u', content: 'hi')];
          final options = AgentConfig(
            enableTemperature: enabled,
            temperature: 0.3,
            reasoningEffort: 'high',
          );
          if (streaming) {
            await client
                .chatStream(messages: messages, options: options)
                .toList();
          } else {
            await client.chat(messages: messages, options: options);
          }
          final generation = body!['generationConfig'] as Map;
          expect(generation.containsKey('temperature'), enabled);
          expect(generation['temperature'], enabled ? 0.3 : null);
        },
      );
    }
  }

  group('Gemini thinking configuration', () {
    for (final streaming in [false, true]) {
      for (final (model, effort, budget, wire) in [
        ('gemini-helium', 'minimal', null, 'MINIMAL'),
        ('google/gemini-helium-latest', 'xhigh', null, 'XHIGH'),
        ('gemini-4-hydrogen', 'xhigh', null, 'XHIGH'),
        ('gemini-4-neon', 'xhigh', null, 'XHIGH'),
        ('google/gemini-4-hydrogen-preview', 'medium', null, 'MEDIUM'),
        ('gemini-4-carbon', 'low', null, 'LOW'),
        ('gemini-4-argon', 'high', null, 'HIGH'),
        ('gemini-3-flash-preview', 'minimal', null, 'MINIMAL'),
        ('gemini-2.5-pro', 'high', 8192, null),
        ('gemini-4-hydrogen', null, null, null),
      ]) {
        test(
          '$model $effort ${streaming ? 'stream' : 'chat'} wire config',
          () async {
            final requests = <Map<String, dynamic>>[];
            final client = GeminiClient(
              apiKey: 'k',
              model: model,
              httpClient: MockClient((request) async {
                requests.add(jsonDecode(request.body) as Map<String, dynamic>);
                return http.Response(
                  streaming
                      ? _finishReasonStream('STOP')
                      : '{"candidates":[{"finishReason":"STOP"}]}',
                  200,
                  headers: {
                    'content-type': streaming
                        ? 'text/event-stream'
                        : 'application/json',
                  },
                );
              }),
            );
            final options = AgentConfig(
              reasoningEffort: effort,
              reasoningBudget: budget,
            );
            final messages = [AgentMessage.user(id: 'u', content: 'hi')];
            if (streaming) {
              await client
                  .chatStream(messages: messages, options: options)
                  .toList();
            } else {
              await client.chat(messages: messages, options: options);
            }
            final generation = requests.single['generationConfig'] as Map;
            if (effort == null) {
              expect(generation.containsKey('thinkingConfig'), isFalse);
            } else {
              final thinking = generation['thinkingConfig'] as Map;
              expect(thinking['thinkingLevel'], wire);
              expect(thinking['thinkingBudget'], budget);
              expect(thinking['includeThoughts'], isTrue);
              expect(
                thinking.containsKey(
                  wire == null ? 'thinkingLevel' : 'thinkingBudget',
                ),
                isFalse,
              );
            }
          },
        );
      }
    }

    for (final (model, options) in [
      ('gemini-4-hydrogen', const AgentConfig(reasoningEffort: 'minimal')),
      ('gemini-4-carbon', const AgentConfig(reasoningEffort: 'xhigh')),
      (
        'gemini-4-hydrogen',
        const AgentConfig(reasoningEffort: 'high', reasoningBudget: 8192),
      ),
    ]) {
      test('$model rejects unsupported thinking config before HTTP', () async {
        var requests = 0;
        final client = GeminiClient(
          apiKey: 'k',
          model: model,
          httpClient: MockClient((_) async {
            requests++;
            return http.Response('{}', 200);
          }),
        );
        await expectLater(
          client.chat(
            messages: [AgentMessage.user(id: 'u', content: 'hi')],
            options: options,
          ),
          throwsArgumentError,
        );
        expect(requests, 0);
      });
    }
  });

  group('GeminiClient failure diagnostics', () {
    late DebugPrintCallback originalDebugPrint;
    late List<String> logs;

    setUp(() {
      logs = [];
      originalDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        logs.add(message ?? '');
      };
    });

    tearDown(() {
      debugPrint = originalDebugPrint;
    });

    for (final streaming in [false, true]) {
      test(
        'preserves JSON Schema in ${streaming ? 'stream' : 'chat'} requests',
        () async {
          final schema =
              jsonDecode(
                    r'''{"type":"object","properties":{"ori_question":{"type":["string","null"]},"options":{"type":"array","items":{"anyOf":[{"type":"integer"},{"type":"string"}]}}},"required":["ori_question"],"additionalProperties":false,"$defs":{"label":{"type":"string"}}}''',
                  )
                  as Map<String, dynamic>;
          final requests = <Map<String, dynamic>>[];
          final client = _make(
            httpClient: MockClient((request) async {
              requests.add(jsonDecode(request.body) as Map<String, dynamic>);
              return http.Response(
                streaming
                    ? _finishReasonStream('STOP')
                    : '{"candidates":[{"finishReason":"STOP"}]}',
                200,
                headers: {
                  'content-type': streaming
                      ? 'text/event-stream'
                      : 'application/json',
                },
              );
            }),
          );
          final messages = [AgentMessage.user(id: 'u1', content: 'hi')];
          final tools = [
            ToolDef(
              name: 'DeepSeekSearch',
              description: 'probe',
              inputSchema: schema,
            ),
          ];
          if (streaming) {
            await client.chatStream(messages: messages, tools: tools).toList();
          } else {
            await client.chat(messages: messages, tools: tools);
          }
          expect(requests, hasLength(1));
          final declaration =
              ((requests.single['tools'] as List).single['functionDeclarations']
                          as List)
                      .single
                  as Map;
          expect(declaration['parametersJsonSchema'], schema);
          expect(declaration.containsKey('parameters'), isFalse);
          expect(logs.join('\n'), contains('status=200'));
        },
      );
    }

    for (final status in [400, 200]) {
      test('records HTTP $status before response failure', () async {
        var requests = 0;
        final client = GeminiClient(
          apiKey: 'diagnostic-secret-key',
          model: 'gemini-test',
          httpClient: MockClient((request) async {
            requests++;
            return http.Response(
              status == 400
                  ? '{"error":{"code":400,"message":"invalid request",'
                        '"status":"INVALID_ARGUMENT"}}'
                  : 'data: {"candidates":"invalid-type"}\n\n',
              status,
              headers: {
                'content-type': status == 400
                    ? 'application/json'
                    : 'text/event-stream',
              },
            );
          }),
        );
        await expectLater(
          client
              .chatStream(
                messages: [AgentMessage.user(id: 'u1', content: 'hi')],
              )
              .toList(),
          throwsA(anything),
        );
        expect(requests, 1);
        final output = logs.join('\n');
        expect(output, contains('http send'));
        expect(output, contains('status=$status'));
        expect(output, isNot(contains('httpSent=false')));
        expect(output, isNot(contains('diagnostic-secret-key')));
      });
    }
  });

  group('GeminiClient.convertMessages', () {
    for (final streaming in [false, true]) {
      for (final queued in [false, true]) {
        test(
          'image tool results stay inside their function response (stream=$streaming queued=$queued)',
          () async {
            final requests = <Map<String, dynamic>>[];
            final client = GeminiClient(
              apiKey: 'k',
              model: 'gemini-4-hydrogen',
              httpClient: MockClient((request) async {
                requests.add(jsonDecode(request.body) as Map<String, dynamic>);
                return http.Response(
                  streaming
                      ? _finishReasonStream('STOP')
                      : '{"candidates":[{"finishReason":"STOP"}]}',
                  200,
                  headers: {
                    'content-type': streaming
                        ? 'text/event-stream'
                        : 'application/json',
                  },
                );
              }),
            );
            final messages = [
              AgentMessage.user(id: 'u', content: 'compare three images'),
              const AgentMessage(
                id: 'a',
                role: AgentMessageRole.assistant,
                blocks: [
                  ToolCallBlock(
                    callId: 'c1',
                    toolName: 'Run',
                    arguments: {},
                    thoughtSignature: [1, 2, 3],
                  ),
                  ToolCallBlock(callId: 'c2', toolName: 'Run', arguments: {}),
                  ToolCallBlock(callId: 'c3', toolName: 'Run', arguments: {}),
                ],
              ),
              for (final id in ['c1', 'c2', 'c3'])
                AgentMessage(
                  id: 'result_$id',
                  role: AgentMessageRole.user,
                  type: AgentMessageType.tool_result,
                  blocks: [
                    ToolResultBlock(
                      toolCallId: id,
                      toolName: 'Run',
                      content: [
                        TextBlock('image $id'),
                        ImageBlock(
                          data: base64Encode(utf8.encode(id)),
                          mimeType: 'image/png',
                        ),
                        if (id == 'c3')
                          const ImageBlock(
                            data: 'ZXh0cmE=',
                            mimeType: 'image/jpeg',
                          ),
                      ],
                    ),
                  ],
                ),
              if (queued)
                AgentMessage.user(id: 'queued', content: 'compare colors'),
            ];
            if (streaming) {
              await client.chatStream(messages: messages).toList();
            } else {
              await client.chat(messages: messages);
            }
            final contents = requests.single['contents'] as List;
            final parts = contents[2]['parts'] as List;
            expect(parts, hasLength(3));
            for (var i = 0; i < 3; i++) {
              final id = 'c${i + 1}';
              final response = parts[i]['functionResponse'] as Map;
              expect(parts[i].keys, ['functionResponse']);
              expect(response['id'], id);
              expect(response['response'], {'output': 'image $id'});
              final media = response['parts'] as List;
              expect(media.first, {
                'inlineData': {
                  'mimeType': 'image/png',
                  'data': base64Encode(utf8.encode(id)),
                },
              });
              expect(media, hasLength(i == 2 ? 2 : 1));
            }
            expect(contents, hasLength(queued ? 4 : 3));
            if (queued) {
              expect(contents.last['parts'], [
                {'text': 'compare colors'},
              ]);
            }
          },
        );
      }
    }

    for (final streaming in [false, true]) {
      test(
        'keeps queued user input separate from tool results (${streaming ? 'stream' : 'chat'})',
        () async {
          final requests = <Map<String, dynamic>>[];
          final client = _make(
            httpClient: MockClient((request) async {
              requests.add(jsonDecode(request.body) as Map<String, dynamic>);
              return http.Response(
                streaming
                    ? _finishReasonStream('STOP')
                    : '{"candidates":[{"finishReason":"STOP"}]}',
                200,
                headers: {
                  'content-type': streaming
                      ? 'text/event-stream'
                      : 'application/json',
                },
              );
            }),
          );
          final messages = [
            AgentMessage.user(id: 'u1', content: 'read both values'),
            const AgentMessage(
              id: 'a1',
              role: AgentMessageRole.assistant,
              blocks: [
                ToolCallBlock(
                  callId: 'c1',
                  toolName: 'Read',
                  arguments: {},
                  thoughtSignature: [1, 2, 3],
                ),
                ToolCallBlock(callId: 'c2', toolName: 'Read', arguments: {}),
              ],
            ),
            for (final id in ['c1', 'c2'])
              AgentMessage(
                id: 'result_$id',
                role: AgentMessageRole.user,
                type: AgentMessageType.tool_result,
                blocks: [
                  ToolResultBlock(
                    toolCallId: id,
                    toolName: 'Read',
                    content: [TextBlock('value for $id')],
                  ),
                ],
              ),
            AgentMessage.user(
              id: 'queued_chat',
              content: 'use the second value',
            ),
            AgentMessage.user(id: 'reminder', content: 'answer briefly'),
          ];
          if (streaming) {
            await client.chatStream(messages: messages).toList();
          } else {
            await client.chat(messages: messages);
          }
          final contents = requests.single['contents'] as List;
          expect(contents.map((c) => c['role']), [
            'user',
            'model',
            'user',
            'user',
          ]);
          final calls = contents[1]['parts'] as List;
          expect(calls.first['thoughtSignature'], 'AQID');
          final results = contents[2]['parts'] as List;
          expect(results.map((p) => p['functionResponse']['id']), ['c1', 'c2']);
          final input = contents.last['parts'] as List;
          expect(input.map((p) => p['text']), [
            'use the second value',
            'answer briefly',
          ]);
        },
      );
    }

    test('skips system messages', () {
      final out = _make().convertMessages([
        AgentMessage.system(id: 's1', content: 'sys'),
        AgentMessage.user(id: 'u1', content: 'hi'),
      ]);
      expect(out.length, 1);
      expect(out.first.toJson()['role'], 'user');
    });

    test('user text message emits text part with role=user', () {
      final out = _make().convertMessages([
        AgentMessage.user(id: 'u1', content: 'hello'),
      ]);
      final json = out.first.toJson();
      expect(json['role'], 'user');
      final parts = (json['parts'] as List).cast<Map>();
      expect(parts.first['text'], 'hello');
    });

    test('user with ImageBlock emits inlineData part', () {
      final out = _make().convertMessages([
        AgentMessage(
          id: 'u1',
          role: AgentMessageRole.user,
          content: 'see',
          blocks: const [ImageBlock(data: 'AAA=', mimeType: 'image/png')],
        ),
      ]);
      final parts = (out.first.toJson()['parts'] as List).cast<Map>();
      expect(parts.length, 2);
      expect(parts.first['text'], 'see');
      final inline = parts.last['inlineData'] as Map;
      expect(inline['mimeType'], 'image/png');
      expect(inline['data'], 'AAA=');
    });

    test('tool_result emits user role with functionResponse part', () {
      final out = _make().convertMessages([
        const AgentMessage(
          id: 'assistant_c1',
          role: AgentMessageRole.assistant,
          blocks: [
            ToolCallBlock(
              callId: 'call_1',
              toolName: 'Read',
              arguments: {'path': '/novel'},
            ),
          ],
        ),
        AgentMessage(
          id: 'tool_c1',
          role: AgentMessageRole.user,
          type: AgentMessageType.tool_result,
          blocks: const [
            ToolResultBlock(
              toolCallId: 'call_1',
              toolName: 'Read',
              content: [TextBlock('result body')],
            ),
          ],
        ),
      ]);
      expect(out.length, 2);
      final json = out.last.toJson();
      expect(json['role'], 'user');
      final part = (json['parts'] as List).first as Map;
      final fr = part['functionResponse'] as Map;
      expect(fr['name'], 'Read');
      expect(fr['id'], 'call_1');
      expect((fr['response'] as Map)['output'], 'result body');
    });

    test('tool_result with isError uses error key', () {
      final out = _make().convertMessages([
        const AgentMessage(
          id: 'assistant_c2',
          role: AgentMessageRole.assistant,
          blocks: [
            ToolCallBlock(callId: 'call_2', toolName: 'X', arguments: {}),
          ],
        ),
        AgentMessage(
          id: 'tool_e',
          role: AgentMessageRole.user,
          type: AgentMessageType.tool_result,
          blocks: const [
            ToolResultBlock(
              toolCallId: 'call_2',
              toolName: 'X',
              isError: true,
              content: [TextBlock('boom')],
            ),
          ],
        ),
      ]);
      final part = (out.last.toJson()['parts'] as List).first as Map;
      final response = (part['functionResponse'] as Map)['response'] as Map;
      expect(response['error'], 'boom');
      expect(response.containsKey('output'), isFalse);
    });

    test(
      'tool_result with image attaches inlineData parts in same user turn',
      () {
        final out = _make().convertMessages([
          const AgentMessage(
            id: 'assistant_c3',
            role: AgentMessageRole.assistant,
            blocks: [
              ToolCallBlock(
                callId: 'call_3',
                toolName: 'Screenshot',
                arguments: {},
              ),
            ],
          ),
          AgentMessage(
            id: 'tool_img',
            role: AgentMessageRole.user,
            type: AgentMessageType.tool_result,
            blocks: const [
              ToolResultBlock(
                toolCallId: 'call_3',
                toolName: 'Screenshot',
                content: [
                  TextBlock('see'),
                  ImageBlock(data: 'BBB=', mimeType: 'image/jpeg'),
                ],
              ),
            ],
          ),
        ]);
        expect(out.length, 2);
        final parts = (out.last.toJson()['parts'] as List).cast<Map>();
        expect(parts.length, 2);
        expect(parts.first.containsKey('functionResponse'), isTrue);
        expect(parts.last.containsKey('inlineData'), isTrue);
      },
    );

    test('consecutive tool_result messages merge into a single user turn', () {
      final out = _make().convertMessages([
        const AgentMessage(
          id: 'assistant_parallel',
          role: AgentMessageRole.assistant,
          blocks: [
            ToolCallBlock(callId: 'c1', toolName: 'A', arguments: {}),
            ToolCallBlock(callId: 'c2', toolName: 'B', arguments: {}),
          ],
        ),
        AgentMessage(
          id: 't1',
          role: AgentMessageRole.user,
          type: AgentMessageType.tool_result,
          blocks: const [
            ToolResultBlock(
              toolCallId: 'c1',
              toolName: 'A',
              content: [TextBlock('r1')],
            ),
          ],
        ),
        AgentMessage(
          id: 't2',
          role: AgentMessageRole.user,
          type: AgentMessageType.tool_result,
          blocks: const [
            ToolResultBlock(
              toolCallId: 'c2',
              toolName: 'B',
              content: [TextBlock('r2')],
            ),
          ],
        ),
      ]);
      expect(out.length, 2);
      final parts = (out.last.toJson()['parts'] as List).cast<Map>();
      expect(parts.length, 2);
    });

    test('consecutive user text messages merge into a single user turn', () {
      final out = _make().convertMessages([
        AgentMessage.user(id: 'u1', content: 'first'),
        AgentMessage.user(id: 'u2', content: 'second'),
      ]);
      expect(out.length, 1);
      final parts = (out.single.toJson()['parts'] as List).cast<Map>();
      expect(parts.map((p) => p['text']), ['first', 'second']);
    });

    test('consecutive assistant messages merge into a single model turn', () {
      final out = _make().convertMessages([
        AgentMessage.user(id: 'u1', content: 'task'),
        AgentMessage.assistant(id: 'a1', content: 'partial'),
        AgentMessage.assistant(id: 'a2', content: 'final'),
      ]);
      expect(out.length, 2);
      expect(out.last.toJson()['role'], 'model');
      final parts = (out.last.toJson()['parts'] as List).cast<Map>();
      expect(parts.map((p) => p['text']), ['partial', 'final']);
    });

    test('assistant with role=model and TextBlock', () {
      final out = _make().convertMessages([
        AgentMessage(
          id: 'a1',
          role: AgentMessageRole.assistant,
          content: 'answer',
        ),
      ]);
      final json = out.first.toJson();
      expect(json['role'], 'model');
      expect(((json['parts'] as List).first as Map)['text'], 'answer');
    });

    test(
      'assistant ToolCallBlock emits functionCall part with id and args',
      () {
        final out = _make().convertMessages([
          AgentMessage(
            id: 'a1',
            role: AgentMessageRole.assistant,
            blocks: const [
              ToolCallBlock(
                callId: 'cid',
                toolName: 'Read',
                arguments: {'path': '/x'},
              ),
            ],
          ),
          const AgentMessage(
            id: 'tool_cid',
            role: AgentMessageRole.user,
            type: AgentMessageType.tool_result,
            blocks: [
              ToolResultBlock(
                toolCallId: 'cid',
                toolName: 'Read',
                content: [TextBlock('ok')],
              ),
            ],
          ),
        ]);
        final json = out.first.toJson();
        expect(json['role'], 'model');
        final part = (json['parts'] as List).first as Map;
        final fc = part['functionCall'] as Map;
        expect(fc['name'], 'Read');
        expect(fc['id'], 'cid');
        expect(fc['args'], {'path': '/x'});
      },
    );

    test('lone surrogate in content sanitized', () {
      final lone = String.fromCharCode(0xD800);
      final out = _make().convertMessages([
        AgentMessage.user(id: 'u1', content: 'x${lone}y'),
      ]);
      final text =
          ((out.first.toJson()['parts'] as List).first as Map)['text']
              as String;
      expect(text.contains('\uFFFD'), isTrue);
    });

    test('ThinkingBlock with empty text is skipped', () {
      final out = _make().convertMessages([
        AgentMessage(
          id: 'a1',
          role: AgentMessageRole.assistant,
          blocks: const [ThinkingBlock('')],
        ),
      ]);
      // empty thinking → no parts → message dropped
      expect(out, isEmpty);
    });

    test(
      'ThinkingBlock with text + signature emits thought:true text part',
      () {
        final out = _make().convertMessages([
          AgentMessage(
            id: 'a1',
            role: AgentMessageRole.assistant,
            blocks: const [ThinkingBlock('reasoning', signature: 'sig')],
          ),
        ]);
        final part = ((out.first.toJson()['parts'] as List).first as Map);
        expect(part['thought'], true);
        expect(part['text'], 'reasoning');
        expect(part.containsKey('thoughtSignature'), isTrue);
      },
    );
  });

  test(
    'Gemini dedicated stream preserves custom host and normalizes version',
    () async {
      final requests = <Uri>[];
      final client = GeminiClient(
        apiKey: 'relay-key',
        model: 'gemini-test',
        baseUrl: ' https://relay.example/proxy/v1beta/?route=chat ',
        streamHttpClientFactory: () => MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            _finishReasonStream('STOP'),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final events = await client
          .chatStream(
            messages: [AgentMessage.user(id: 'user', content: 'hello')],
          )
          .toList();
      expect(events, isNotEmpty);
      expect(requests, hasLength(1));
      expect(requests.single.host, 'relay.example');
      expect(
        requests.single.path,
        '/proxy/v1beta/models/gemini-test:streamGenerateContent',
      );
      expect(requests.single.queryParameters['route'], 'chat');
      expect(requests.single.queryParameters['key'], 'relay-key');
    },
  );

  group('GeminiClient.chatStream', () {
    test(
      'cancel closes the dedicated stream client before response headers',
      () async {
        final streamClient = _BlockingClient();
        final client = GeminiClient(
          apiKey: 'k',
          model: 'gemini-2.0-flash',
          streamHttpClientFactory: () => streamClient,
        );
        final errors = <Object>[];
        final done = Completer<void>();

        client
            .chatStream(
              messages: [AgentMessage.user(id: 'u1', content: 'hi')],
            )
            .listen((_) {}, onError: errors.add, onDone: done.complete);

        await streamClient.sendStarted.future;
        client.cancel();
        await done.future;

        expect(streamClient.closed, isTrue);
        expect(errors, hasLength(1));
      },
      timeout: const Timeout(Duration(seconds: 2)),
    );

    const finishReasons = {
      'STOP': StreamFinishReason.stop,
      'MAX_TOKENS': StreamFinishReason.length,
      'SAFETY': StreamFinishReason.contentFilter,
      'RECITATION': StreamFinishReason.contentFilter,
      'MALFORMED_FUNCTION_CALL': StreamFinishReason.unknown,
    };

    for (final entry in finishReasons.entries) {
      test('maps ${entry.key} to ${entry.value.name}', () async {
        final client = _make(
          httpClient: _GeminiSseMockClient(_finishReasonStream(entry.key)),
        );

        final events = await client
            .chatStream(
              messages: [AgentMessage.user(id: 'u1', content: 'continue')],
            )
            .toList();

        expect(
          events.whereType<StreamComplete>().single.finishReason,
          entry.value,
        );
      });
    }

    test('maps prompt-level block reason to contentFilter', () async {
      final body =
          'data: ${jsonEncode({
            'promptFeedback': {'blockReason': 'PROHIBITED_CONTENT'},
          })}\n\n';
      final client = _make(httpClient: _GeminiSseMockClient(body));

      final events = await client
          .chatStream(
            messages: [AgentMessage.user(id: 'u1', content: 'continue')],
          )
          .toList();

      expect(
        events.whereType<StreamComplete>().single.finishReason,
        StreamFinishReason.contentFilter,
      );
    });

    test('completes when an inline error follows a terminal chunk', () async {
      final body =
          'data: ${jsonEncode({
            'candidates': [
              {'finishReason': 'STOP'},
            ],
            'usageMetadata': {'promptTokenCount': 10, 'candidatesTokenCount': 2, 'totalTokenCount': 12},
          })}\n\n'
          'event: error\n'
          'data: {"error":{"message":"late relay error"}}\n\n';
      final client = _make(httpClient: _GeminiSseMockClient(body));

      final events = await client
          .chatStream(
            messages: [AgentMessage.user(id: 'u1', content: 'continue')],
          )
          .toList();

      expect(events.whereType<StreamComplete>(), hasLength(1));
      expect(
        events.whereType<StreamComplete>().single.finishReason,
        StreamFinishReason.stop,
      );
      expect(events.whereType<StreamComplete>().single.usage?.totalTokens, 12);
    });
  });
}

class _GeminiSseMockClient extends http.BaseClient {
  _GeminiSseMockClient(this.body);

  final String body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.method, 'POST');
    expect(
      request.url.path,
      '/v1beta/models/gemini-2.0-flash:streamGenerateContent',
    );
    expect(request.url.queryParameters['alt'], 'sse');
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }
}

class _BlockingClient extends http.BaseClient {
  final sendStarted = Completer<void>();
  final _response = Completer<http.StreamedResponse>();
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sendStarted.complete();
    return _response.future;
  }

  @override
  void close() {
    if (closed) {
      return;
    }
    closed = true;
    _response.completeError(http.ClientException('Client is already closed.'));
  }
}
