// 职责: 从导演领域定义生成静态能力合同和预设查询结果。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/entities.dart
//   lib/shared/models/director/pose.dart
//   lib/shared/models/director/properties.dart
//   lib/shared/models/director/locations.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
import 'attachments.dart';
import 'catalog_search.dart';
import 'document.dart';
import 'entities.dart';
import 'local_prop.dart';
import 'locations.dart';
import 'path.dart';
import 'pose.dart';
import 'presets.dart';
import 'properties.dart';
import '../production/settings.dart';

Json _shape(String required, Json properties, [String optional = '']) => {
  'type': 'object',
  'required': required.isEmpty ? <String>[] : required.split(' '),
  'additionalProperties': false,
  'properties': {
    for (final name in [...required.split(' '), ...optional.split(' ')])
      if (name.isNotEmpty) name: properties[name],
  },
};
Json _number(num min, num max, [String unit = 'scalar']) => {
  'type': 'number',
  'finite': true,
  'minimum': min,
  'maximum': max,
  'unit': unit,
};
Json _vector(num limit, [String unit = 'meters']) => {
  'type': 'array',
  'length': 3,
  'items': _number(-limit, limit, unit),
};
const _quaternion = {
  'type': 'array',
  'length': 4,
  'items': 'finite number',
  'normalization': 'nonzero xyzw quaternion normalized to unit length',
};
const _direction = {
  'type': 'array',
  'length': 3,
  'items': 'finite number',
  'normalization': 'nonzero direction normalized to unit length',
};
const _id = {'type': 'string', 'format': 'UUID', 'globally_unique': true};
const _reference = {
  'type': 'string',
  'reference': 'existing document resource id',
};
const _color = {'type': 'string', 'pattern': r'^#[0-9A-Fa-f]{6}$'};
const _boolean = {'type': 'boolean'};
Json _enum(Iterable<dynamic> values) => {'enum': values.toList()};

Json directorSchema() {
  final frame = {
    'type': 'integer',
    'minimum': 0,
    'maximum': 'duration_frames',
    'unit': 'frame',
  };
  final easing = _enum(TrackEasing.values.map((e) => e.name));
  final cutFields = {
    'id': _id,
    'frame': frame,
    'camera_id': _reference,
    'caption': {
      'type': 'string',
      'minLength': 1,
      'maxLength': cameraCutCaptionMaxLength,
      'trimmed': true,
    },
  };
  final pose = _shape(poseParameters.map((p) => p.id).join(' '), {
    for (final p in poseParameters)
      p.id: {
        ..._number(
          p.min,
          p.max,
          p.id == 'root_offset_y'
              ? 'local meters before object scale/rotation'
              : 'degrees',
        ),
        'default': p.initial,
      },
  });
  final targets = {
    for (final kind in cameraTargetRequiredFields.keys)
      kind: _shape(cameraTargetRequiredFields[kind]!, {
        'type': _enum([kind]),
        'position': _vector(cameraPositionLimit),
        'object_id': _reference,
        'actor_id': _reference,
        'offset': _vector(cameraPositionLimit, 'target local meters'),
        'bone': _enum(humanoidBones),
      }),
  };
  final propertyValues = <String, Json>{
    for (final property in directorProperties.values)
      property.id: {
        ...switch (property.kind) {
          PropertyKind.vector => {
            ..._vector(objectPositionLimit),
            'camera_limit': cameraPositionLimit,
          },
          PropertyKind.rotation => _quaternion,
          PropertyKind.scale => {
            'type': 'array',
            'length': 3,
            'items': _number(property.min!, property.max!),
            'actor_uniform': true,
            'actor_maximum': actorScaleLimit,
          },
          PropertyKind.color => _color,
          PropertyKind.visible => _boolean,
          PropertyKind.pose => pose,
          PropertyKind.target => {'type': 'object', 'variants': targets},
          PropertyKind.scalar => _number(
            property.min!,
            property.max!,
            property.id == 'roll'
                ? 'unwrapped degrees'
                : property.id == 'focal_length_mm'
                ? 'millimeters'
                : property.id == 'focus_distance_m'
                ? 'meters'
                : property.id == 'aperture_fstop'
                ? 'f-number; zero disables depth of field'
                : 'intensity',
          ),
          PropertyKind.direction => _direction,
        },
        'interpolation': switch (property.kind) {
          PropertyKind.rotation => 'shortest-arc quaternion slerp',
          PropertyKind.direction =>
            'shortest great-circle direction slerp; dot <= -0.999999 requires hold or intermediate key',
          PropertyKind.color => 'linear-sRGB',
          PropertyKind.visible => 'hold only',
          PropertyKind.target =>
            'resolve both references at sampled frame, then interpolate world points',
          PropertyKind.pose =>
            'all 26 scalars together, no angle wrapping or automatic grounding',
          _ =>
            'numeric linear; smoothstep eases time; hold switches at next key',
        },
      },
  };
  final cameraFields = <String, dynamic>{
    'id': _id,
    'name': {
      'type': 'string',
      'minLength': 1,
      'maxLength': 40,
      'trimmed': true,
    },
    'position': _vector(cameraPositionLimit),
    'orientation_mode': _enum(sceneCameraRequiredFields.keys),
    'focal_length_mm': propertyValues['focal_length_mm'],
    'focus_distance_m': {
      ...propertyValues['focus_distance_m']!,
      'default': 10.0,
    },
    'aperture_fstop': {...propertyValues['aperture_fstop']!, 'default': 0.0},
    for (final entry in cameraOpticsRanges.entries)
      entry.key: _number(
        entry.value.$1,
        entry.value.$2,
        entry.key == 'sensor_height_mm' ? 'millimeters' : 'meters',
      ),
    'rotation': _quaternion,
    'camera_target': propertyValues['camera_target'],
    'reference_up': _direction,
    'roll': propertyValues['roll'],
    'deleted_at': {'type': 'metadata'},
  };
  final geometryValues = <String, dynamic>{
    for (final key in ['start', 'end', 'center'])
      key: _vector(objectPositionLimit),
    for (final key in ['radius', 'width', 'depth'])
      key: _number(pathMinDimension, pathMaxDimension, 'meters'),
    'plane_rotation': _quaternion,
    'start_angle': _number(-pathAngleLimit, pathAngleLimit, 'degrees'),
    'start_corner': {'type': 'integer', 'minimum': 0, 'maximum': 3},
    'clockwise': _boolean,
    'closed': _boolean,
    'points': {
      'type': 'array',
      'minItems': 2,
      'items': _vector(objectPositionLimit),
    },
    'nodes': {
      'type': 'array',
      'minItems': 2,
      'items': _shape('position smooth', {
        'position': _vector(objectPositionLimit),
        'smooth': _boolean,
        'in_handle': _vector(objectPositionLimit),
        'out_handle': _vector(objectPositionLimit),
      }, 'in_handle out_handle'),
      'smooth_rule':
          'present nonzero handles point in opposite collinear directions',
    },
  };
  final attachment = {
    'actor_id': _reference,
    'bone': _enum(humanoidBones),
    'start_frame': frame,
    'end_frame': frame,
    'offset': _vector(objectPositionLimit, 'bone local meters'),
    'rotation': _quaternion,
  };
  final objectFields = <String, dynamic>{
    'attachments': {
      'type': 'array',
      'items': _shape(attachmentRequiredFields, attachment, 'end_frame'),
      'rule': 'Prop only. Sorted by start_frame without overlaps.',
    },
    'id': _id,
    'kind': _enum(['actor', 'prop']),
    'name': cameraFields['name'],
    'pivot_m': {
      ..._vector(objectPositionLimit, 'unscaled object-local meters'),
      'rule':
          'Props only. Defaults to the original origin [0,0,0]. Static rotation pivot and attachment point.',
    },
    'model_lights': {
      ..._shape('geometry_key overrides', {
        'geometry_key': {
          'type': 'string',
          'pattern': LocalProp.geometryPattern,
        },
        'overrides': {
          'type': 'array',
          'items': _shape('index', {
            'index': {
              'type': 'integer',
              'minimum': 0,
              'maximum': LocalProp.maxNodes - 1,
            },
            'intensity': _number(0, maxLightIntensity),
            'color': _color,
          }, 'intensity color'),
        },
      }),
      'rule':
          'Local props only. Match geometry_key. Unique zero-based light indices in depth-first node order. Supply intensity or color or both. Empty overrides resets all.',
    },
    'material': {
      ..._shape('', {
        'metallic': _number(0, 1),
        'roughness': _number(0, 1),
        for (final k in materialMapKeys)
          k: {
            'type': 'string',
            'pattern': r'^[0-9a-f]{64}$',
            'reference': 'Local image digest from stagings import-texture',
          },
      }, 'metallic roughness ${materialMapKeys.join(' ')}'),
      'rule':
          'Props only. Static overrides. Write the whole material, {} clears it. At most $maxMaterialTextures unique (map type, digest) pairs per scene.',
    },
    'emissive_strength': {
      ...propertyValues['emissive_strength']!,
      'rule': 'Props only. Defaults to 0. Emits the sampled prop color.',
    },
    'geometry_key': {
      'actor': actorGeometries,
      'prop': propGeometries,
      'local_prop_pattern': LocalProp.geometryPattern,
    },
    'set_dressing': {
      'type': 'boolean',
      'rule': 'Built-in props only. Marks scenery placed with a location.',
    },
    'local_size_m': {
      'type': 'array',
      'length': 3,
      'items': _number(0, 1000, 'meters'),
      'rule':
          'Required only for local props. At least two axes must be positive.',
    },
    for (final key in ['position', 'rotation', 'scale', 'color', 'visible'])
      key: propertyValues[key],
    'pose': {
      'actor': pose,
      'prop': _enum(['none']),
    },
    'catalog_id': {
      'type': ['string', 'null'],
      'reference': 'work character; unique among actors',
    },
    'deleted_at': cameraFields['deleted_at'],
  };
  final xz = {
    'type': 'array',
    'length': 2,
    'axes': ['x', 'z'],
    'items': _number(-objectPositionLimit, objectPositionLimit, 'meters'),
  };
  final points = {'type': 'array', 'items': xz, 'minItems': 1};
  final yaw = _number(-3600, 3600, 'degrees');
  final group = {
    'type': 'string',
    'minLength': 1,
    'maxLength': 80,
    'trimmed': true,
  };
  final item = _shape('id kind points', {
    'id': _id,
    'kind': _enum(worldKinds),
    'points': points,
    'visible': _boolean,
    'group': group,
    'color': _color,
    'yaw': yaw,
    'scale': _number(.1, renderScaleLimit),
    'width': _number(.05, 500, 'meters'),
    'count': {'type': 'integer', 'minimum': 1, 'default': worldRouteCount},
  }, 'visible group color yaw scale width count');
  return {
    'document': _shape(DirectorDocument.requiredFields, {
      'format': _enum(['reveric.director']),
      'version': _enum([1]),
      'world': _shape('', {
        'seed': {'type': 'integer', 'minimum': 0, 'maximum': worldSeedMax},
        'hour': _number(0, 24, 'hours'),
        'weather': _enum(worldWeather),
        'ground': _enum(worldGrounds),
        'ground_color': _color,
        'background': _enum(worldBackgrounds),
        'background_image': {
          'type': 'string',
          'pattern': r'^[0-9a-f]{64}$',
          'reference': 'Local background SHA-256, required for image mode',
        },
        'gradient_top': _color,
        'gradient_bottom': _color,
        'sunlight': _boolean,
        'fog': _enum(worldFogModes),
        'fog_color': _color,
        'fog_density': _number(0, 1),
        'crowd': _boolean,
        'terrain': _shape('', {
          'size': _number(10, 8192, 'meters'),
          'relief': _number(0, 2),
        }, 'size relief'),
        'items': {'type': 'array', 'items': item},
      }, '${newWorld().keys.join(' ')} background_image'),
      'id': _id,
      'revision': {
        'type': 'integer',
        'minimum': 0,
        'maximum': 9007199254740991,
      },
      'title': {
        'type': 'string',
        'minLength': 1,
        'maxLength': 80,
        'trimmed': true,
      },
      'units': _enum(['meters']),
      'up_axis': _enum(['Y']),
      'fps': _enum([DirectorDocument.frameRate]),
      'duration_frames': {
        'type': 'integer',
        'minimum': DirectorDocument.minFrames,
        'maximum': DirectorDocument.maxFrames,
      },
      'output': _shape('width height background', {
        'width': {'type': 'integer'},
        'height': {'type': 'integer'},
        'background': _color,
        'aspect_mode': _enum(['auto']),
      }, 'aspect_mode'),
      'lighting': _shape('ambient_intensity key_intensity key_direction', {
        for (final key in [
          'ambient_intensity',
          'key_intensity',
          'key_direction',
          'key_color',
        ])
          key: propertyValues['lighting.$key'],
        'key_shadows': _boolean,
        'lights': {
          'type': 'array',
          'maxItems': maxLocalLights,
          'items':
              _shape('kind position color intensity range', {
                  'kind': _enum(['point', 'spot']),
                  'position': _vector(objectPositionLimit),
                  'color': _color,
                  'intensity': _number(
                    0,
                    maxLightIntensity,
                    'intensity at 1 meter',
                  ),
                  'range': _number(
                    0,
                    objectPositionLimit,
                    'meters; 0 means infinite',
                  ),
                  'direction': _direction,
                  'angle': _number(1, 89, 'cone half-angle in degrees'),
                }, 'direction angle')
                ..['rule'] =
                    'direction and angle required for spot, forbidden for point',
        },
      }, 'key_color key_shadows lights'),
      'objects': {'type': 'array', 'items': 'object'},
      'cameras': {'type': 'array', 'items': 'camera'},
      'tracks': {'type': 'array', 'items': 'track'},
      'motion_paths': {'type': 'array', 'items': 'path'},
      'camera_moves': {'type': 'array', 'items': 'move'},
      'camera_cuts': {'type': 'array', 'items': 'cut'},
      'default_camera_id': _reference,
    }, 'world'),
    'object': _shape(
      sceneObjectRequiredFields,
      objectFields,
      sceneObjectOptionalFields,
    ),
    'camera': {
      for (final mode in sceneCameraRequiredFields.keys)
        mode: _shape(
          sceneCameraRequiredFields[mode]!,
          cameraFields,
          sceneCameraOptionalFields,
        ),
    },
    'pose': pose,
    'camera_target': targets,
    'properties': propertyValues,
    'properties_by_target': {
      'actor': propertiesFor(object: {'kind': 'actor'}),
      'prop': propertiesFor(object: {'kind': 'prop'}),
      for (final mode in sceneCameraRequiredFields.keys)
        'camera_$mode': propertiesFor(camera: {'orientation_mode': mode}),
      'document_id': propertiesFor(lighting: true),
    },
    'track': _shape(PropertyTrack.requiredFields, {
      'id': _id,
      'target_id': _reference,
      'property': _enum(directorProperties.keys),
      'keys': {
        'type': 'array',
        'minItems': 1,
        'items': _shape(PropertyKey.requiredFields, {
          'frame': frame,
          'value': {'schema': 'properties[property]'},
          'easing': easing,
        }),
      },
    }),
    'path': _shape(MotionPath.requiredFields, {
      'id': _id,
      'target_id': _reference,
      'kind': _enum(pathKinds),
      'start_frame': frame,
      'end_frame': frame,
      'easing': easing,
      'orient_to_path': _boolean,
      'geometry': {
        'variants': {
          for (final kind in pathKinds)
            kind: _shape(MotionPath.geometryFields[kind]!, geometryValues),
        },
      },
    }),
    'move': _shape(CameraMove.requiredFields, {
      'id': _id,
      'camera_id': _reference,
      'kind': _enum(moveKinds),
      'start_frame': frame,
      'end_frame': frame,
    }),
    'cut': _shape(cameraCutRequiredFields, cutFields, 'caption'),
    'command_inputs': {
      'set_cut': _shape('frame camera_id', cutFields, 'caption'),
      'set_lights': {
        'lights': 'Replaces document.lighting.lights; [] clears local lights.',
        'key_shadows': _boolean,
      },
      'attach_prop': {
        ..._shape('prop_id actor_id', {
          'prop_id': _reference,
          'preset': _enum(attachmentPresetIds),
          ...attachment,
        }, 'bone preset start_frame end_frame offset rotation'),
        'rule':
            'Use exactly one of bone or preset. Explicit offset and rotation override preset values.',
      },
      'detach_prop': _shape('prop_id frame', {
        'prop_id': _reference,
        'frame': frame,
      }),
      'set_world': {
        'world':
            'document.world patch, explicit items replaces all, null clears world',
        'environment':
            'Solid ground uses terrain.size and ground_color. Solid background uses output.background. sunlight=false keeps manual lighting independent of hour and weather. Custom fog uses fog_color and fog_density.',
      },
      'load_location': {
        'preset': _enum(locationPresets),
        'categories': locationCategories,
        'rule':
            'Requires no world items or set dressing. Expands into editable world items and props. Preserves hour and weather for ${landscapePresets.join(', ')}. Other presets supply both.',
      },
      'add_world_item': {'data': 'world item, id optional'},
      'edit_world_item': {
        'id': _reference,
        'data':
            'partial world item, id and kind immutable, null clears optional fields',
      },
      'remove_world_item': {'id': _reference},
      'move_world_group': {'group': group, 'offset': xz},
      'edit_world_group': {'group': group, 'data': 'group, visible or both'},
      'remove_world_group': {'group': group},
      'layout_row': _shape('kind points spacing', {
        'kind': _enum(worldPointKinds),
        'points': {...points, 'minItems': 2},
        'spacing': _number(.05, objectPositionLimit * 4, 'meters'),
        'offset': _number(-objectPositionLimit, objectPositionLimit, 'meters'),
        'yaw': yaw,
        'group': group,
        'color': _color,
        'scale': _number(.1, renderScaleLimit),
      }, 'offset yaw group color scale'),
      'perform_actor': _shape('target_id action start_frame end_frame', {
        'target_id': _reference,
        'action': _enum(poseIds),
        'start_frame': frame,
        'end_frame': frame,
        'destination': _vector(objectPositionLimit),
      }, 'destination'),
      'stage_script': _shape('cast beats', {
        'cast': {
          'type': 'array',
          'minItems': 1,
          'items': _shape('name geometry_key', {
            'name': {'type': 'string', 'maxLength': 40, 'unique': true},
            'geometry_key': _enum(actorGeometries),
            'position': _vector(objectPositionLimit),
            'catalog_id': {'type': 'string', 'maxLength': 256},
          }, 'position catalog_id'),
        },
        'beats': {
          'type': 'array',
          'minItems': 1,
          'items': _shape('actor', {
            'actor': 'cast name',
            'to': 'other cast name',
            'line': {'type': 'string', 'minLength': 1, 'maxLength': 1000},
            'action': _enum(poseIds),
            'seconds': _number(
              .25,
              DirectorDocument.maxFrames / DirectorDocument.frameRate,
              'seconds',
            ),
            'destination': _vector(objectPositionLimit),
          }, 'to line action seconds destination'),
        },
      }),
    },
    'world_layout': {
      'defaults': newWorld(),
      'single_point': worldPointKinds,
      'path': worldPathKinds,
      'default_widths': worldWidths,
      'vertex_budget': worldVertexBudget,
      'terrain_vertices': terrainVertices,
      'vertex_costs': worldVertexCosts,
      'rules': [
        'Single points accept yaw (+Z toward +X) and scale. Paths use absolute XZ points and width, at least two distinct adjacent points, except single wall/paving stamps.',
        'Only route takes count; it has neither width nor color. Budget counts point units, path segments (at least one), route count plus 8 vertices per route segment. Hidden items count too.',
        'layout_row returns generated ids, yaw relative to tangent, offset positive toward local +X. Groups are exact names.',
      ],
    },
    'output_sizes': {
      'auto': 'even width and height between 2 and 1920',
      'fixed': [
        for (final ratio in ProductionSettings.ratios)
          for (final resolution in ProductionSettings.resolutions)
            [
              ProductionSettings.dimensions(ratio, resolution).$1,
              ProductionSettings.dimensions(ratio, resolution).$2,
            ],
      ],
    },
    'limits': {'bytes': DirectorDocument.maxBytes},
    'control_rules': [
      'attach_prop defaults to frame 0 through the last frame. Without preset, offset defaults to zero and rotation to identity. Same start replaces the segment. Bone-local transforms override world position and rotation, preserving prop scale and visibility.',
      'detach_prop at start removes the segment. At end_frame or later the release transform holds or interpolates toward the next manual key. Keys from end_frame take precedence.',
      'Integer frames. Intervals [start_frame,end_frame), start < end. Endpoint is editable/audited, MP4 excludes it.',
      'One track per target/property, ordered unique frames. Before first key use base; after last hold. Removing last key removes track.',
      'Paths control actor position and optionally upright rotation; constant arc-length progress after easing. Raw paths do not create gait.',
      'Pencil simplification <= $pencilTolerance meters; pen arc subdivision <= $pathArcTolerance meters. Nonzero path length; coordinates remain within world bounds.',
      'Same-target paths and same-camera moves cannot overlap. Manual interpolation cannot cross a controlled channel. Use replace=true explicitly or bake before editing.',
      'Control endpoints hold until next explicit control. Replacement preserves outside frames. Bake checks all frames including endpoint and fails atomically on capacity/error.',
      'Pose root_offset_y is local Y before object scale/rotation, applied once. Presets do not change object position.',
      'Moves use smoothstep and derive starts from preceding controls. Subject moves require object/bone camera_target in look_at mode.',
      'Camera orientation mode is whole-camera configuration; mode change preserves framing and requires existing direction animation to be removed explicitly.',
      'far must be greater than near. Target must exist, differ from camera position, and produce a finite direction. Reference up starts a continuous orientation frame.',
      'stage_script needs one camera and no objects except set dressing, no tracks, paths, moves or cuts. Each beat requires line or action. Existing world layout and explicit cast positions are preserved. Automatic marks on a passable bridge use deck height.',
      'stage_script and perform_actor require destination for walk/run only. Use the starting Y on level ground. Only passable bridges adjust height automatically. For bridge travel Y may also be the bank level or the calculated end height. Author stairs and other elevation changes with manual 3D paths.',
      'Cut takes effect immediately at its frame; before first cut use default_camera_id. Deletion must handle all external references in the same raw edits batch.',
      'Unknown fields and removed action collections are rejected. Omit world for an empty stage. Numerical validation does not certify visual quality.',
    ],
    'move_channels': {
      for (final mode in sceneCameraRequiredFields.keys)
        mode: {
          for (final kind in moveKinds) kind: moveChannels(kind, mode).toList(),
        },
    },
  };
}

Json directorPresets({
  Json options = const {},
  List<LocalProp> localProps = const [],
  ({Json zh, Json en})? locationLabels,
}) {
  if (options['catalog'] == 'locations') {
    if (locationLabels == null) {
      throw StateError('Location catalog requires director translations');
    }
    return _locationCatalog(options, locationLabels.zh, locationLabels.en);
  }
  if (options['catalog'] == 'assets') {
    return _assetCatalog(options, localProps);
  }
  for (final key in _catalogFilters) {
    if (options.containsKey(key)) {
      invalid(key, 'requires_assets_or_locations_catalog');
    }
  }
  const catalogs = ['props', 'poses', 'cameras', 'moves'];
  final catalog = options['catalog'];
  if (options.containsKey('catalog')) {
    choice(catalog, 'catalog', [...catalogs, 'attachments']);
  }
  final available = <String, List<String>>{
    'props': propGeometries,
    'poses': poseIds,
    'cameras': cameraPresets,
    'moves': moveKinds,
    'attachments': attachmentPresetIds,
  };
  List<String>? ids;
  if (options.containsKey('ids')) {
    if (catalog == null) {
      invalid('catalog', 'required_with_ids');
    }
    final raw = options['ids'];
    if (raw is! List || raw.isEmpty) {
      invalid('ids', 'expected_nonempty_array');
    }
    for (var i = 0; i < raw.length; i++) {
      choice(raw[i], 'ids[$i]', available[catalog]!);
    }
    ids = raw.cast<String>();
  }

  if (catalog == 'attachments') {
    return {
      'attachments': [
        for (final id in ids ?? attachmentPresetIds)
          attachmentPresetInfo(id, details: ids != null),
      ],
    };
  }

  Json detail(String category, String id) {
    switch (category) {
      case 'props':
        return _propDetail(propByGeometry(id)!);
      case 'poses':
        return {
          'id': id,
          'variants': [
            for (final geometry in actorGeometries)
              {
                'geometry_key': geometry,
                'pose': posePreset(id, geometry).toJson(),
              },
          ],
        };
      case 'moves':
        final move = movePreset(id);
        return {
          'id': id,
          'group': move.group,
          'subject_required': move.subject,
        };
      default:
        return {'id': id};
    }
  }

  return {
    for (final category in catalog == null ? catalogs : [catalog as String])
      category: [
        for (final id in ids ?? available[category]!)
          if (ids == null) {'id': id} else detail(category, id),
      ],
  };
}

Json _propDetail(PropPreset prop) => {
  'id': prop.geometry,
  'group': prop.group,
  'dimensions_m': prop.size,
  'bbox_min_m': prop.minimum,
  'bbox_max_m': prop.maximum,
  'origin': prop.origin,
  'direction': prop.direction,
  'default_scale': [1, 1, 1],
  'default_position': prop.defaultPosition,
  'support_heights_m': prop.supportHeights,
};

const _catalogFilters = ['query', 'group', 'limit', 'offset'];

Json _assetCatalog(Json options, List<LocalProp> localProps) {
  final local = {for (final item in localProps) item.geometry: item};

  Json entry(String id, bool details) {
    if (propByGeometry(id) case final prop?) {
      return {
        if (details)
          ..._propDetail(prop)
        else ...{
          'id': id,
          'group': prop.group,
        },
        'geometry_key': id,
        'name': prop.zh,
        'en': prop.en,
        if (details) ...{
          'triangles': prop.triangles,
          if (prop.lodTriangles > 0) 'lod_triangles': prop.lodTriangles,
        },
      };
    }
    if (local[id] case final item?) {
      return {
        'id': id,
        'group': 'local',
        'geometry_key': id,
        'name': item.name,
        'local_size_m': item.size,
        if (details) ...{
          'origin': 'bottom_center',
          'default_scale': [1, 1, 1],
          'default_position': [0, 0, 0],
        },
      };
    }
    return {
      'id': id,
      'group': 'world',
      'kind': id,
      'name': worldTitles[id]!.$1,
      'en': worldTitles[id]!.$2,
      'placement': worldPointKinds.contains(id) ? 'point' : 'path',
      if (details) ...{
        'default_width_m': ?worldWidths[id],
        if (id == 'route') 'default_count': worldRouteCount,
      },
    };
  }

  return _searchCatalog(
    options,
    groups: [...propGroups, 'world', 'local'],
    available: [...propGeometries, ...worldKinds, ...local.keys],
    entry: entry,
    searchEntry: (id, item) =>
        builtinSearchEntries[id] ?? CatalogEntry.local(local[id]!),
  );
}

Json _locationCatalog(Json options, Json zh, Json en) {
  final settings = {
    for (final group in locationSettings.entries)
      for (final id in group.value) id: group.key,
  };
  return _searchCatalog(
    options,
    groups: locationSettings.keys.toList(),
    available: locationPresets,
    entry: (id, details) {
      final group = settings[id]!;
      final types = [
        for (final type in locationTypes.entries)
          if (type.value.contains(id)) type.key,
      ];
      return {
        'id': id,
        'name': zh['director.world_$id'] as String,
        'en': en['director.world_$id'] as String,
        'description': zh['director.world_${id}_hint'] as String,
        'group': group,
        'group_name': zh['director.world_setting_$group'] as String,
        'types': types,
        if (details) 'preserves_environment': landscapePresets.contains(id),
      };
    },
    searchEntry: (id, item) => CatalogEntry(
      id,
      [item['name'], item['en']],
      [
        item['description'],
        en['director.world_${id}_hint'],
        locationSearchTerms[id]!,
        item['group'],
        item['group_name'],
        en['director.world_setting_${item['group']}'],
        for (final type in item['types']) ...[type, zh['director.world_$type']],
      ].join(' '),
    ),
  );
}

Json _searchCatalog(
  Json options, {
  required List<String> groups,
  required List<String> available,
  required Json Function(String id, bool details) entry,
  required CatalogEntry Function(String id, Json item) searchEntry,
}) {
  final catalog = options['catalog'] as String;
  final group = options['group'];
  if (options.containsKey('group')) {
    choice(group, 'group', groups);
  }
  if (options.containsKey('query')) {
    label(options['query'], 'query', 128);
  }
  final query = options['query'] as String?;
  final limit = options.containsKey('limit')
      ? options['limit']
      : (catalog == 'locations' ? 8 : 20);
  final offset = options.containsKey('offset') ? options['offset'] : 0;
  if (limit is! int || limit < 1 || limit > 50) {
    invalid('limit', 'expected_integer_1_to_50');
  }
  if (offset is! int || offset < 0) {
    invalid('offset', 'expected_nonnegative_integer');
  }
  if (options.containsKey('ids')) {
    if (_catalogFilters.any(options.containsKey)) {
      invalid('ids', 'cannot_combine_with_filters');
    }
    final ids = options['ids'];
    if (ids is! List || ids.isEmpty || ids.length > 50) {
      invalid('ids', 'expected_1_to_50_ids');
    }
    for (final (i, id) in ids.indexed) {
      if (id is! String || !available.contains(id)) {
        invalid('ids[$i]', 'unknown_value');
      }
    }
    return {
      catalog: [for (final id in ids) entry(id, true)],
    };
  }

  final candidates = <String, Json>{};
  for (final id in available) {
    final item = entry(id, false);
    if (group != null && group != item['group']) {
      continue;
    }
    candidates[id] = item;
  }
  final matches = query == null
      ? candidates.keys
      : searchCatalog(
          query,
          candidates.entries.map((e) => searchEntry(e.key, e.value)),
        );
  return {
    'groups': groups,
    'total': matches.length,
    catalog: [
      for (final id in matches.skip(offset).take(limit)) candidates[id]!,
    ],
    if (offset + limit < matches.length) 'next_offset': offset + limit,
  };
}
