// 职责: 校验脚本的 GLSL 与静态网格，调用桌面端随包的 impellerc 并缓存编译产物。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/shader_prelude.dart
//   lib/shared/services/compose/gpu_programs.dart
// 遵循的 Rules: .agents/rules/file-access.md

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../utils/storage_paths.dart';
import 'draw_list.dart';

const _types = {'float': 'x', 'vec2': 'xy', 'vec3': 'xyz', 'vec4': 'xyzw'};
const _reserved = {
  'resolution',
  'time',
  'frame',
  'progress',
  'PI',
  'TAU',
  'uv',
  'main',
  'mainImage',
  'mainVertex',
  'sampleSource',
};
final _identifier = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$');
final _inputName = RegExp(r'^[a-z][a-zA-Z0-9]{0,63}$');
final _compiler = File(
  p.join(
    p.dirname(Platform.resolvedExecutable),
    Platform.isWindows ? 'impellerc.exe' : 'impellerc',
  ),
);
final _log = AppLogger.forModule('ComposeShader');
Future<Digest>? _compilerId;

Future<Digest> _readCompilerId() => _compilerId ??= sha256
    .bind(_compiler.openRead())
    .first
    .catchError((Object error, StackTrace stack) {
      _compilerId = null;
      Error.throwWithStackTrace(error, stack);
    });

Future<void> _queue = Future.value();

Future<List<ComposeProgram>> compileComposeShaders(Object? raw) async {
  if (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows) {
    throw const ComposeException(
      'unsupported',
      'Custom shaders require the desktop app.',
    );
  }
  if (raw is! List || raw.isEmpty || raw.length > 8) {
    throw const ComposeException(
      'resource_limit',
      'Expected 1..8 shader definitions.',
    );
  }
  if (!await _compiler.exists()) {
    throw const ComposeException(
      'shader_unavailable',
      'The desktop app is missing its impellerc executable.',
    );
  }
  final programs = <ComposeProgram>[];
  var vertices = 0;
  try {
    final dir = Directory(
      p.join(RevericPaths.supportRoot, 'cache', 'compose_shaders'),
    );
    await RevericPaths.requireNoLinks(
      Directory(RevericPaths.supportRoot),
      dir.path,
    );
    await dir.create(recursive: true);
    for (final entry in raw) {
      if (entry is! Map ||
          entry['name'] is! String ||
          (entry['name'] as String).length > 64) {
        throw const ComposeException(
          'invalid_script',
          'Invalid shader definition.',
        );
      }
      final name = entry['name'] as String;
      final mesh = entry.containsKey('grid');
      final input = entry['input'] == true;
      final uniforms = _fields(entry['uniforms'], name, 16);
      final inputs = entry['inputs'];
      final samplers = <String>[];
      if (entry.containsKey('inputs')) {
        if (mesh ||
            entry.containsKey('input') ||
            inputs is! List ||
            inputs.length != 2 ||
            inputs[0] == inputs[1]) {
          throw ComposeException(
            'invalid_script',
            'Expected two distinct inputs on a standalone fragment in $name.',
            details: {'shader': name, 'field': 'inputs'},
          );
        }
        for (final (i, slot) in inputs.indexed) {
          if (slot is! String || !_inputName.hasMatch(slot)) {
            throw ComposeException(
              'invalid_script',
              'Input names must start with a lowercase ASCII letter and contain at most 64 letters or digits.',
              details: {'shader': name, 'field': 'inputs[$i]'},
            );
          }
          final sampler = 'sample${slot[0].toUpperCase()}${slot.substring(1)}';
          if (uniforms.containsKey(slot) || uniforms.containsKey(sampler)) {
            throw ComposeException(
              'invalid_script',
              'Input $slot or $sampler conflicts with a uniform in $name.',
              details: {'shader': name, 'field': 'inputs[$i]'},
            );
          }
          samplers.add(sampler);
        }
      }
      final varyings = mesh
          ? _fields(entry['varyings'], name, 4)
          : <String, String>{};
      if (varyings.keys.any(uniforms.containsKey)) {
        throw ComposeException(
          'invalid_script',
          'Duplicate shader variable in $name.',
        );
      }
      Float32List? data;
      Uint16List? indices;
      if (mesh) {
        final grid = entry['grid'], values = entry['data'];
        if (input ||
            grid is! List ||
            grid.length != 2 ||
            grid.any((v) => v is! int || v < 1 || v > 65534)) {
          throw ComposeException('invalid_script', 'Invalid grid in $name.');
        }
        final cols = grid[0] as int, rows = grid[1] as int;
        final count = (cols + 1) * (rows + 1);
        vertices += count;
        if (count > 65535 ||
            vertices > 131072 ||
            values is! Float32List ||
            values.length != count * 6 ||
            values.any((v) => !v.isFinite)) {
          throw ComposeException(
            'invalid_script',
            'Invalid mesh data in $name.',
          );
        }
        data = values;
        indices = Uint16List(cols * rows * 6);
        var n = 0;
        for (var i = 0; i < cols; i++) {
          for (var j = 0; j < rows; j++) {
            final k = i * (rows + 1) + j;
            indices[n++] = k;
            indices[n++] = k + rows + 1;
            indices[n++] = k + 1;
            indices[n++] = k + 1;
            indices[n++] = k + rows + 1;
            indices[n++] = k + rows + 2;
          }
        }
      }
      final sources = {
        if (mesh)
          'vertex': _source(
            name,
            entry['vertex'],
            uniforms,
            varyings,
            vertex: true,
            input: false,
          ),
        'fragment': _source(
          name,
          entry['fragment'],
          uniforms,
          varyings,
          vertex: false,
          input: input,
          samplers: samplers,
        ),
      };
      final compilerId = await _readCompilerId();
      final key = sha256.convert(
        utf8.encode('$compilerId:${jsonEncode(sources)}'),
      );
      // 串行处理首次编译，避免同时启动多个高内存的编译器进程。
      final task = _queue.then((_) => _load(dir, key, name, sources));
      _queue = task.then<void>(
        (_) {},
        onError: (Object _) {
          /* 错误由下方的 await task 传给调用方。 */
        },
      );
      programs.add(
        ComposeProgram(
          name: name,
          key: key.toString(),
          bundle: await task,
          input: input,
          dualInput: samplers.isNotEmpty,
          uniformCount: uniforms.length,
          vertices: data,
          indices: indices,
        ),
      );
    }
  } on FileSystemException catch (e) {
    throw ComposeException(
      'shader_unavailable',
      'Cannot prepare shader bundle: ${e.message} ${e.osError}',
    );
  } on ProcessException catch (e) {
    throw ComposeException(
      'shader_unavailable',
      'Cannot start impellerc: ${e.message}',
    );
  }
  return List.unmodifiable(programs);
}

Map<String, String> _fields(Object? raw, String name, int max) {
  if (raw is! Map || raw.length > max) {
    throw ComposeException(
      'invalid_script',
      'Expected a shader variable map with at most $max entries in $name.',
    );
  }
  final result = <String, String>{};
  for (final key in raw.keys) {
    if (key is! String ||
        !_identifier.hasMatch(key) ||
        _reserved.contains(key) ||
        key.startsWith('rv_') ||
        key.startsWith('gl_') ||
        !_types.containsKey(raw[key])) {
      throw ComposeException(
        'invalid_script',
        'Invalid shader variable $key in $name.',
        details: {'shader': name, 'field': key},
      );
    }
    result[key] = raw[key] as String;
  }
  return result;
}

// 只接受有常量上限的计数循环。使用独立的内部计数器，用户代码不能修改退出条件。
String _checkedCode(String name, String stage, Object? code) {
  Never fail(String reason, {int? line}) => throw ComposeException(
    'shader_compile_error',
    reason,
    details: {'shader': name, 'stage': stage, 'line': ?line, 'message': reason},
  );
  if (code is! String ||
      code.trim().isEmpty ||
      utf8.encode(code).length > 16384) {
    fail('Expected 1..16384 bytes of GLSL.');
  }
  if (code.contains(RegExp(r'[#\\\x00]'))) {
    fail('Preprocessor directives, escapes and NUL are not allowed.');
  }
  final source = code.replaceAllMapped(
    RegExp(r'//[^\r\n]*|/\*[\s\S]*?\*/'),
    (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
  );
  final tokens = RegExp(
    r'[{}]|\b(?:while|do|for|layout|uniform|buffer|shared|attribute|varying|in|out|inout|coherent|volatile|restrict|readonly|writeonly|gl_\w*|rv_\w*|sampler\w*|image\w*|atomic\w*)\b',
  );
  final loop = RegExp(
    r'for\s*\(\s*int\s+(\w+)\s*=\s*0\s*;\s*\1\s*<\s*([1-9]\d{0,2})\s*;\s*(?:\+\+\s*\1|\1\s*\+\+)\s*\)\s*\{',
  );
  // 每层花括号保存当前嵌套乘积。普通块继承外层，只有 for 的循环体乘入上限。
  final bounds = <int>[1];
  var nextBound = 1, start = 0;
  final text = StringBuffer();
  for (final token in tokens.allMatches(source)) {
    if (token[0] == '{') {
      bounds.add(bounds.last * nextBound);
      nextBound = 1;
      continue;
    }
    if (token[0] == '}') {
      if (bounds.length > 1) {
        bounds.removeLast();
      }
      continue;
    }
    final match = loop.matchAsPrefix(source, token.start);
    final line = '\n'.allMatches(source.substring(0, token.start)).length + 1;
    if (match == null || token.start < start) {
      final word = token[0]!;
      final hint = switch (word) {
        'for' || 'while' || 'do' =>
          'Use for(int i=0;i<8;i++){...} with a literal bound from 1 to 256.',
        'uniform' => 'Declare uniforms in the shader options.',
        'in' || 'out' || 'inout' =>
          'Use unqualified helper parameters and return values. Stage inputs and outputs are supplied by Compose.',
        'layout' => 'Compose supplies the shader layout.',
        _ when word.startsWith('sampler') =>
          'Use input:true and sampleSource(uv) for a filter or declare two named inputs for a fragment.',
        _ when word.startsWith('gl_') || word.startsWith('rv_') =>
          'Names starting with gl_ or rv_ are reserved.',
        _ => 'This token is outside the supported GLSL subset.',
      };
      fail('Unsupported GLSL token "$word". $hint', line: line);
    }
    final count = int.parse(match[2]!);
    if (bounds.last * count > 256) {
      fail('Loop bound or nested product exceeds 256 iterations.', line: line);
    }
    nextBound = count;
    final counter = 'rv_i${token.start}';
    text
      ..write(source.substring(start, token.start))
      ..write(
        'for(int $counter=0;$counter<$count;++$counter){ int ${match[1]}=$counter;',
      )
      ..write('\n' * '\n'.allMatches(match[0]!).length);
    start = match.end;
  }
  return (text..write(source.substring(start))).toString();
}

String _source(
  String name,
  Object? code,
  Map<String, String> uniforms,
  Map<String, String> varyings, {
  required bool vertex,
  required bool input,
  List<String> samplers = const [],
}) {
  final stage = vertex ? 'vertex' : 'fragment';
  final body = _checkedCode(name, stage, code);
  final fields = StringBuffer(),
      assignments = StringBuffer(),
      slots = StringBuffer();
  for (final (i, e) in uniforms.entries.indexed) {
    fields.writeln('${e.value} ${e.key};');
    slots.writeln('vec4 p$i;');
    assignments.writeln('${e.key}=rv_params.p$i.${_types[e.value]};');
  }
  for (final (i, e) in varyings.entries.indexed) {
    fields.writeln(
      'layout(location=${i + 1}) ${vertex ? "out" : "in"} ${e.value} ${e.key};',
    );
  }
  for (final (i, sampler) in samplers.indexed) {
    fields.writeln('''
uniform sampler2D rv_image$i;
vec4 $sampler(vec2 p) {
  vec2 border=0.5/rv_params.size.zw;
  vec4 c=texture(rv_image$i,clamp(p,border,1.0-border));
  return vec4(c.rgb/max(c.a,0.00001),c.a);
}
''');
  }
  // Retain both bindings when mainImage uses only one. Width is always positive.
  // Use a single exit in main for the Windows shader translator.
  final fragmentColor = samplers.isEmpty
      ? 'mainImage(uv)'
      : 'rv_params.size.z < 0.0 ? texture(rv_image0,uv)+texture(rv_image1,uv) : mainImage(uv)';
  return '''#version 460 core
uniform ${vertex ? 'VertexParams' : 'FragmentParams'} {
  vec4 clock;
  vec4 size;
  vec4 crop;
  vec4 texel;
  mat4 transform;
  $slots
} rv_params;
const float PI=3.141592653589793;
const float TAU=6.283185307179586;
vec2 resolution;
float time, frame, progress;
$fields
${vertex ? """
layout(location=0) in vec2 rv_grid;
layout(location=1) in vec4 rv_attr;
layout(location=0) out vec2 uv;
""" : """
layout(location=0) in vec2 uv;
layout(location=0) out vec4 rv_color;
"""}
${input ? """
uniform sampler2D rv_image;
vec4 sampleSource(vec2 p) {
  vec2 border=min(rv_params.texel.xy*0.5,rv_params.crop.zw*0.5);
  vec2 coord=rv_params.crop.xy+clamp(p*rv_params.crop.zw,border,rv_params.crop.zw-border);
  vec4 c=texture(rv_image,coord);
  return vec4(c.rgb/max(c.a,0.00001),c.a);
}
""" : ""}
#line 1
$body
void main(){
  resolution=rv_params.size.xy;
  time=rv_params.clock.x;
  frame=rv_params.clock.y;
  progress=rv_params.clock.z;
  $assignments
  ${vertex ? """
  uv=rv_grid;
  vec4 p=rv_params.transform*vec4(mainVertex(rv_grid,rv_attr),0.0,1.0);
  // Keep the fixed interleaved vertex layout even when the script ignores attr.
  p.xy+=rv_attr.xy*rv_params.texel.z;
  gl_Position=vec4((2.0*p.xy/rv_params.size.zw-p.w)*vec2(1.0,-1.0),0.0,p.w);
  """ : """
  vec4 c=clamp($fragmentColor,0.0,1.0);
  rv_color=vec4(c.rgb*c.a,c.a)*rv_params.clock.w;
  """}
}
''';
}

Future<Uint8List> _load(
  Directory dir,
  Digest key,
  String name,
  Map<String, String> sources,
) async {
  // 检查完整的源码键和内容摘要后再向引擎传入字节。
  const maxBytes = 4 * 1024 * 1024;
  final file = File(p.join(dir.path, '$key.shaderbundle'));
  if (await file.exists() && await file.length() <= maxBytes + 64) {
    final cached = await file.readAsBytes();
    if (cached.length > 64 && listEquals(cached.sublist(0, 32), key.bytes)) {
      final payload = Uint8List.sublistView(cached, 64);
      if (listEquals(cached.sublist(32, 64), sha256.convert(payload).bytes)) {
        return payload;
      }
    }
  }
  final tmp = await dir.createTemp('compile-');
  try {
    final manifest = <String, Object>{};
    for (final e in sources.entries) {
      final filename = e.key == 'vertex' ? 'surface.vert' : 'surface.frag';
      await File(p.join(tmp.path, filename)).writeAsString(e.value);
      manifest[e.key] = {'type': e.key, 'file': filename};
    }
    final proc = await Process.start(
      _compiler.path,
      [
        '--sl=output.shaderbundle',
        '--shader-bundle=${jsonEncode(manifest)}',
        '--verbose',
      ],
      workingDirectory: tmp.path,
      includeParentEnvironment: false,
    );
    Future<String> diagnostic(Stream<List<int>> stream) async {
      final bytes = BytesBuilder();
      await for (final chunk in stream) {
        if (bytes.length < 8192) {
          bytes.add(chunk);
        }
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    }

    final err = diagnostic(proc.stderr), out = diagnostic(proc.stdout);
    var timedOut = false;
    final result = await proc.exitCode.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        timedOut = true;
        proc.kill(ProcessSignal.sigkill);
        return proc.exitCode;
      },
    );
    final log = '${await err}\n${await out}'.trim();
    if (timedOut) {
      throw ComposeException(
        'timeout',
        'Timed out compiling $name.',
        details: {'shader': name},
      );
    }
    if (result != 0) {
      final match = RegExp(
        r'(vertex|fragment):(\d+):\s*error:\s*([^\n]+)',
      ).firstMatch(log);
      final stage =
          match?[1] ?? (log.contains('"vertex"') ? 'vertex' : 'fragment');
      final line = int.tryParse(match?[2] ?? '');
      final reason =
          match?[3] ??
          (log.isEmpty ? 'impellerc exited with code $result' : log);
      throw ComposeException(
        'shader_compile_error',
        '$name $stage ${line ?? ""}: $reason',
        details: {
          'shader': name,
          'stage': stage,
          'line': ?line,
          'message': reason,
          'exit_code': result,
        },
      );
    }
    final output = File(p.join(tmp.path, 'output.shaderbundle'));
    if (await output.length() > maxBytes) {
      throw const ComposeException(
        'resource_limit',
        'Shader bundle exceeds 4 MiB.',
      );
    }
    final bytes = await output.readAsBytes();
    final cached = BytesBuilder(copy: false)
      ..add(key.bytes)
      ..add(sha256.convert(bytes).bytes)
      ..add(bytes);
    final cachedBytes = cached.takeBytes();
    final staged = await File(
      p.join(tmp.path, 'cache'),
    ).writeAsBytes(cachedBytes);
    await staged.rename(file.path);
    await _pruneCache(dir, file, cachedBytes.length);
    return bytes;
  } finally {
    await tmp.delete(recursive: true);
  }
}

// 仅在串行编译队列写入新产物时裁剪，保留刚写入的文件和较新的编译结果。
final _bundleName = RegExp(r'^[0-9a-f]{64}\.shaderbundle$');

Future<void> _pruneCache(Directory dir, File newest, int bytes) async {
  const maxFiles = 256, maxBytes = 128 * 1024 * 1024;
  final entries = <({File file, FileStat stat})>[];
  try {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File ||
          entity.path == newest.path ||
          !_bundleName.hasMatch(p.basename(entity.path))) {
        continue;
      }
      final stat = await entity.stat();
      if (stat.type == FileSystemEntityType.file) {
        bytes += stat.size;
        entries.add((file: entity, stat: stat));
      }
    }
    if (entries.length < maxFiles && bytes <= maxBytes) {
      return;
    }
    entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
    var count = entries.length + 1;
    for (final entry in entries) {
      if (count <= maxFiles && bytes <= maxBytes) {
        break;
      }
      await entry.file.delete();
      bytes -= entry.stat.size;
      count--;
    }
  } on FileSystemException catch (error, stack) {
    _log.error(
      'Failed to prune compiled shader cache',
      error: error,
      stackTrace: stack,
    );
  }
}
