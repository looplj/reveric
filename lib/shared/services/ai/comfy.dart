// 职责: 读取 ComfyUI 服务器工作流、上传素材、提交任务并按远端回执查询最终产物。
// 关联文件:
//   lib/shared/services/ai/comfy_graph.dart
//   lib/shared/services/ai/image/comfy.dart
//   lib/shared/services/ai/video/comfy.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
import 'dart:convert';
import 'package:easy_localization/easy_localization.dart' show tr;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/comfy_workflow.dart';
import '../../models/generation/provider_result.dart';
import '../plugins/files.dart';
import 'comfy_canvas.dart';
import 'comfy_graph.dart';
import 'media_polling_policy.dart';

final _log = AppLogger.forModule('ComfyUI');

typedef ComfyPrompt = ({http.Request request, String output});

class ComfyHttpFailure extends ProviderFailure {
  const ComfyHttpFailure({
    required super.code,
    required super.message,
    required super.detail,
    required this.statusCode,
    this.retryAfter,
  });
  final int statusCode;
  final Duration? retryAfter;
}

class ComfyClient {
  ComfyClient(this.provider, this.httpClient);
  final AiProvider provider;
  final http.Client httpClient;
  ComfyJson? _info;
  Map<String, String> get headers => {
    if (provider.hasApiKey)
      'Authorization': 'Bearer ${provider.effectiveApiKey.trim()}',
  };

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(provider.effectiveBaseUrl.trim());
    if (!{'http', 'https'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const FormatException('Invalid ComfyUI base URL');
    }
    final root = base.path
        .replaceFirst(RegExp(r'/+$'), '')
        .replaceFirst(RegExp(r'/api$'), '');
    return base.replace(path: '$root/api/$path', queryParameters: query);
  }

  Future<dynamic> _send(http.BaseRequest req) async {
    req.headers.addAll(headers);
    req.followRedirects = false;
    final result = await http.Response.fromStream(
      await httpClient.send(req).timeout(const Duration(seconds: 60)),
    ).timeout(const Duration(seconds: 60));
    final body = utf8.decode(result.bodyBytes, allowMalformed: true);
    if (_log.isDebugEnabled) {
      _log.debug(
        '${req.method} ${req.url} HTTP ${result.statusCode} body=$body',
      );
    }
    if (result.statusCode < 200 || result.statusCode >= 300) {
      final code = switch (result.statusCode) {
        401 || 403 => 'authentication',
        429 => 'rate_limited',
        >= 500 when req.url.path.endsWith('/prompt') => 'submission_unknown',
        >= 500 => 'unavailable',
        _ => 'rejected',
      };
      _log.warning('${req.method} ${req.url} HTTP ${result.statusCode}');
      String? message;
      if (body.trimLeft().startsWith('{')) {
        try {
          final failure = jsonDecode(body) as Map;
          final error = failure['error'];
          if (error is Map && error['message'] is String) {
            message = error['message'] as String;
          }
          if (failure['node_errors'] case final Map errors) {
            for (final e in errors.entries) {
              final items = e.value is Map ? e.value['errors'] : null;
              if (items case [{'message': final String reason}, ...]) {
                message = '#${e.key} · $reason';
                break;
              }
            }
          }
        } on FormatException catch (error) {
          _log.warning('ComfyUI invalid HTTP error body: $error');
        }
      }
      throw ComfyHttpFailure(
        statusCode: result.statusCode,
        retryAfter: MediaPollingPolicy.retryAfter(
          result.headers['retry-after'],
        ),
        code: code,
        message: message ?? tr(LocaleKeys.providerComfyFailed),
        detail: 'HTTP ${result.statusCode}',
      );
    }
    return jsonDecode(body);
  }

  Future<dynamic> _get(String path, [Map<String, String>? query]) =>
      _send(http.Request('GET', _uri(path, query)));
  Future<List<String>> list() async {
    final names =
        await _get('userdata', {
              'dir': 'workflows',
              'recurse': 'true',
              'split': 'false',
            })
            as List;
    return names
        .whereType<String>()
        .where((n) => n.endsWith('.json'))
        .toSet()
        .toList()
      ..sort();
  }

  Future<ComfyGraph> read(String model) async {
    if (!model.endsWith('.json') ||
        model.split('/').any((v) => v.isEmpty || v == '..' || v == '.')) {
      throw const FormatException('Invalid workflow name');
    }
    final raw =
        await _get('userdata/${Uri.encodeComponent('workflows/$model')}')
            as ComfyJson;
    _info ??= await _get('object_info') as ComfyJson;
    return ComfyGraph(raw, _info!);
  }

  Future<ComfyPrompt> prepare({
    required String model,
    required Map<String, dynamic> defaults,
    required PluginFileScope files,
    required Map<String, Object?> references,
    required String prompt,
    required bool video,
    String? resolution,
    String? ratio,
    String? size,
    int? seconds,
    bool? audio,
    bool? promptExtend,
  }) async {
    try {
      final spec = ComfyWorkflow.fromJson(defaults['comfyui'] as ComfyJson);
      final graph = await read(model);
      if (spec.video != video || !graph.accepts(spec)) {
        throw ProviderFailure(
          code: 'configuration_required',
          message: tr(LocaleKeys.providerComfyChanged),
        );
      }
      final b = spec.bindings;
      final seeds = defaults['comfySeeds'] as Map?;
      graph.apply(
        spec,
        seeds?.cast<String, int>() ?? spec.seedValues(files.taskId),
        prompt: prompt,
        ratio: ratio,
        resolution: resolution,
        size: size,
        seconds: seconds,
        audio: audio,
        promptExtend: promptExtend,
      );
      if (!references.keys.every(b.containsKey)) {
        throw ProviderFailure(
          code: 'invalid_request',
          message: tr(LocaleKeys.providerComfyInvalid),
        );
      }
      for (final e in references.entries) {
        final f = files.resolve(e.value);
        final ext = f.name.split('.').last;
        final upload = http.MultipartRequest('POST', _uri('upload/image'))
          ..fields.addAll({'type': 'input', 'subfolder': 'reveric'})
          ..files.add(
            http.MultipartFile(
              'image',
              f.file.openRead(),
              f.size,
              filename: '${const Uuid().v4()}.$ext',
            ),
          );
        final saved = await _send(upload) as ComfyJson;
        final name = saved['name'] as String;
        final sub = saved['subfolder'] as String? ?? '';
        if (name.isEmpty) {
          throw const FormatException('Empty upload receipt');
        }
        graph.set(b[e.key]!, sub.isEmpty ? name : '$sub/$name');
      }
      final request = http.Request('POST', _uri('prompt'))
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = utf8.encode(
          jsonEncode({'prompt': graph.nodes, 'client_id': const Uuid().v4()}),
        );
      return (request: request, output: b['output']!);
    } on ProviderFailure {
      rethrow;
    } catch (error, stack) {
      _log.warning('ComfyUI prepare failed $error\n$stack');
      throw ProviderFailure(
        code: error is FormatException
            ? 'configuration_required'
            : 'unavailable',
        message: tr(LocaleKeys.providerComfyFailed),
        detail: '${error.runtimeType}',
      );
    }
  }

  Future<ProviderSubmitted> queue(ComfyPrompt prompt) async {
    try {
      final receipt = await _send(prompt.request);
      final id = receipt['prompt_id'] as String;
      if (id.isEmpty) {
        throw const FormatException('Missing prompt_id');
      }
      return ProviderSubmitted(
        id,
        state: {
          'output': prompt.output,
          'queryUrl': _uri('history/${Uri.encodeComponent(id)}').toString(),
        },
      );
    } on ProviderFailure {
      rethrow;
    } catch (error, stack) {
      _log.warning('ComfyUI submit $error\n$stack');
      throw ProviderFailure(
        code: 'submission_unknown',
        message: tr(LocaleKeys.providerComfyFailed),
        detail: '${error.runtimeType}',
      );
    }
  }

  Future<ProviderQueryResult> query(
    ProviderQueryInput input, {
    required bool video,
  }) async {
    final id = input.remoteTaskId;
    final path = 'history/${Uri.encodeComponent(id)}';
    final state = input.state;
    if (state == null ||
        state['output'] is! String ||
        state['queryUrl'] != _uri(path).toString()) {
      throw ProviderFailure(
        code: 'configuration_required',
        message: tr(LocaleKeys.providerComfyChanged),
      );
    }
    final entry = (await _get(path) as Map)[id];
    if (entry == null) {
      final queue = await _get('queue') as Map;
      bool has(String group) => (queue[group] as List).any(
        (row) => row is List && row.elementAtOrNull(1) == id,
      );
      final queued = has('queue_pending');
      if (queued || has('queue_running')) {
        return ProviderPending(
          queued: queued,
          state: state.containsKey('misses')
              ? (Map.of(state)..remove('misses'))
              : null,
        );
      }
      final misses = (state['misses'] as int? ?? 0) + 1;
      return misses >= 3
          ? const ProviderUnknown('ComfyUI job missing from history and queue')
          : ProviderPending(state: {...state, 'misses': misses});
    }
    final status = entry['status'];
    if (status?['status_str'] == 'error') {
      return ProviderFailed(
        ProviderFailure(
          code: 'rejected',
          message: tr(LocaleKeys.providerComfyExecutionFailed),
        ),
      );
    }
    if (status?['completed'] == false) {
      return ProviderPending();
    }
    final result = entry['outputs']?[state['output']] as Map?;
    final outputs = <ProviderUrlOutput>[];
    for (final key in ['images', 'gifs', 'videos', 'video']) {
      for (final item in (result?[key] as List? ?? []).whereType<Map>()) {
        final file = item['filename'] as String?;
        if (file == null || file.isEmpty) {
          continue;
        }
        final isVideo = RegExp(
          r'\.(mp4|webm|mov|mkv|m4v|avi)$',
          caseSensitive: false,
        ).hasMatch(file);
        if (isVideo != video) {
          continue;
        }
        final uri = _uri('view', {
          'filename': file,
          'subfolder': item['subfolder'] as String? ?? '',
          'type': item['type'] as String? ?? 'output',
        });
        outputs.add(ProviderUrlOutput(uri.toString(), headers: headers));
      }
    }
    if (outputs.isEmpty || video && outputs.length != 1) {
      return ProviderFailed(
        ProviderFailure(
          code: 'invalid_response',
          message: tr(LocaleKeys.providerComfyOutputFailed),
        ),
      );
    }
    return ProviderSucceeded(outputs);
  }
}
