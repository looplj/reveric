// 职责: 按 ComfyUI 节点定义将保存的画布转换为可执行的 API 图。
// 关联文件:
//   lib/shared/services/ai/comfy_graph.dart
//   lib/shared/services/ai/comfy.dart

typedef ComfyJson = Map<String, dynamic>;

class ComfyCanvas {
  ComfyCanvas(this.info);
  final ComfyJson info;
  final fixed = <String>{};
  final graph = <String, ComfyJson>{};

  void read(ComfyJson raw) {
    if (raw['nodes'] is List && raw['links'] is! List) {
      throw const FormatException('Missing canvas links');
    }
    if (raw['nodes'] is! List) {
      for (final e in raw.entries) {
        if (e.value case {'class_type': String _, 'inputs': final Map inputs}) {
          graph[e.key] = {
            ...e.value as ComfyJson,
            'inputs': ComfyJson.from(inputs),
          };
        }
      }
    } else {
      final nodes = {
        for (final n in (raw['nodes'] as List).cast<ComfyJson>())
          n['id'].toString(): n,
      };
      final links = <String, List<dynamic>>{};
      for (final l in raw['links'] as List) {
        if (l is List) {
          links[l[0].toString()] = [l[1].toString(), l[2]];
        } else if (l is Map) {
          links[l['id'].toString()] = [
            l['origin_id'].toString(),
            l['origin_slot'],
          ];
        }
      }
      Object? resolve(dynamic link, Set<String> seen) {
        final source = links[link.toString()];
        if (source == null || !seen.add(link.toString())) {
          throw FormatException('Invalid canvas link $link');
        }
        final node = nodes[source.first];
        if (node == null || node['mode'] == 2) {
          return null;
        }
        final type = node['type'];
        if (type == 'PrimitiveNode') {
          return (node['widgets_values'] as List).first;
        }
        if (type == 'Reroute' || node['mode'] == 4) {
          final sockets = (node['inputs'] as List).cast<Map>();
          final expected = (node['outputs'] as List? ?? []).elementAtOrNull(
            source[1] as int,
          )?['type'];
          final live = sockets.where(
            (s) =>
                s['link'] != null &&
                (type == 'Reroute' || s['type'] == expected),
          );
          if (live.isEmpty) {
            return null;
          }
          return resolve(live.first['link'], seen);
        }
        return source;
      }

      for (final e in nodes.entries) {
        final n = e.value;
        final type = n['type'] as String;
        if (n['mode'] == 2 ||
            n['mode'] == 4 ||
            const {
              'Note',
              'MarkdownNote',
              'Reroute',
              'PrimitiveNode',
              'Label (rgthree)',
            }.contains(type)) {
          continue;
        }
        final schema = info[type];
        if (schema is! Map) {
          throw FormatException('Missing ComfyUI node $type');
        }
        final values = n['widgets_values'];
        final inputs = <String, dynamic>{};
        final sockets = (n['inputs'] as List? ?? []).cast<Map>();
        final wired = {
          for (final s in sockets)
            if (s['link'] != null) s['name']: resolve(s['link'], {}),
        };
        var index = 0;
        // V3 的组合框按当前选项就地展开子控件，和后续控件共用同一个值序列。
        void readWidgets(Map groups, String prefix, {Map? order}) {
          for (final group in ['required', 'optional']) {
            final fields = groups[group] as Map? ?? {};
            final names = order?[group] as List? ?? fields.keys;
            for (final key in names) {
              final name = '$prefix$key';
              final field = fields[key] as List?;
              if (field == null || field.isEmpty) {
                continue;
              }
              final kind = field.first;
              final options = field.elementAtOrNull(1);
              if (options is Map &&
                  (options['forceInput'] == true ||
                      options['hidden'] == true)) {
                continue;
              }
              if (kind is! List &&
                  !const {
                    'COMBO',
                    'COMFY_DYNAMICCOMBO_V3',
                    'INT',
                    'FLOAT',
                    'STRING',
                    'BOOLEAN',
                  }.contains(kind)) {
                continue;
              }
              if (values is Map) {
                if (!values.containsKey(name)) {
                  continue;
                }
                inputs[name] = values[name];
              } else {
                if (values is! List || index >= values.length) {
                  continue;
                }
                if (wired.containsKey(name) &&
                    sockets.any(
                      (s) => s['name'] == name && s['widget'] == null,
                    )) {
                  continue;
                }
                inputs[name] = values[index++];
              }
              if (kind == 'COMFY_DYNAMICCOMBO_V3') {
                final optionsList = options['options'] as List;
                final choice = optionsList
                    .whereType<Map>()
                    .where((o) => o['key'] == inputs[name])
                    .firstOrNull;
                if (choice == null) {
                  throw FormatException('Unknown ComfyUI option $type.$name');
                }
                readWidgets(choice['inputs'] as Map, '$name.');
                continue;
              }
              if (values is! List) {
                continue;
              }
              if ((name == 'seed' ||
                      name == 'noise_seed' ||
                      options is Map &&
                          options['control_after_generate'] == true) &&
                  index < values.length &&
                  const {
                    'fixed',
                    'increment',
                    'decrement',
                    'randomize',
                  }.contains(values[index])) {
                if (values[index++] == 'fixed') {
                  fixed.add('${e.key}.$name');
                }
              }
            }
          }
        }

        readWidgets(
          schema['input'] as Map? ?? const {},
          '',
          order: schema['input_order'] as Map?,
        );
        for (final entry in wired.entries) {
          if (entry.value != null) {
            inputs[entry.key as String] = entry.value;
          }
        }
        graph[e.key] = {
          'class_type': type,
          'inputs': inputs,
          '_meta': {'title': n['title'] ?? type},
        };
      }
    }
    if (graph.isEmpty) {
      throw const FormatException('Empty ComfyUI graph');
    }
  }
}
