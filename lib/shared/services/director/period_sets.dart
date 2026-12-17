// 职责: 以可单独调度的建筑、陈设、道路和人流搭建古装片场。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/models/director/stock.dart
part of 'locations.dart';

const _wood = '#62392A';
const _lacquer = '#9C2924';
const _brass = '#D9A95A';
const _ink = '#354248';

// 地毯用平面叠出边饰，保持顶面低于自动走位的台阶阈值。
void _wovenMat(_Location s, double x, double z, double size, String color) {
  s.prop('plane', x, z, y: .015, scale: size, color: color);
  s.prop('plane', x, z, y: .022, scale: size - .12, color: _brass);
  s.prop('plane', x, z, y: .029, scale: size - .18, color: color);
}

void _bonsai(_Location s, double x, double z, String plant) {
  s.prop('period_incense', x, z);
  s.box(x, z, .48, .15, .4, '#376A60', y: .98);
  s.prop(plant, x, z, y: 1.13, scale: .19);
}

void _standard(_Location s, double x, double z, double side) {
  s.box(x, z, .54, .3, .54, _ink);
  s.box(x, z, .12, 4.5, .12, _wood, y: .3);
  s.box(x + side * .74, z, 1.36, 2.15, .1, _lacquer, y: 2.34);
  s.box(x + side * .74, z, 1.36, .14, .1, _brass, y: 2.2);
  s.box(x + side * .74, z + .11, .22, 1.4, .12, _brass, y: 2.78);
}

void _teaPair(_Location s, double x, double z) {
  s.prop('period_tea_table', x, z);
  s.prop('daily_teapot', x, z, y: .72);
  for (final side in _Location.sides) {
    s.prop('period_horseshoe', x + side * .98, z, yaw: -90 * side);
    s.prop('daily_gaiwan', x + side * .34, z, y: .72);
  }
}

void _writingDesk(_Location s, double x, double z) {
  s.prop('period_writing_desk', x, z);
  s.prop('period_official_chair', x, z - .92);
  s.prop('book', x + .53, z, y: .81, yaw: -17, color: '#32485D');
  s.prop('daily_envelope', x - .22, z + .16, y: .81, yaw: 7);
  s.prop('candlestick', x - .66, z - .08, y: .81, color: _brass);
}

void _spearStand(_Location s, double x, double z) {
  s.box(x, z, 1.85, .18, .55, _wood);
  s.box(x, z - .13, 1.85, .15, .17, _wood, y: 1.18);
  for (final side in _Location.sides) {
    s.box(x + side * .83, z - .13, .12, 1, .17, _wood, y: .18);
  }
  for (var i = -2; i <= 2; i++) {
    s.prop('spear', x + i * .31, z, y: .18, color: '#898D8E');
  }
}

// 以正 Z 为摄影机入口。对称轴用于朝会、仪式，私室将对话区偏向一侧。
final Map<String, void Function(_Location)> _periodSets = {
  'night_market': (s) {
    s.hour = 20;
    s.line('road', 0, -11, 0, 23, 'center', width: 13);
    s.line('water', -33, -16, 33, -16, 'north', width: 9.6);
    s.put('bridge', 0, -16, 'north', yaw: 90);
    s.prop('heritage_teahouse', 0, -27);
    s.prop('transit_rowboat', 8, -14, yaw: 76);
    s.prop('heritage_paifang', 0, 18);
    for (final side in _Location.sides) {
      final flank = side < 0 ? 'west' : 'east';
      for (var i = 0; i < 3; i++) {
        s.prop(
          i == 1 ? 'heritage_inn' : 'heritage_shop',
          side * 12,
          14.0 * i - 6,
          yaw: -90 * side,
        );
      }
      for (var i = 0; i < 6; i++) {
        final z = i * 4.4 - 8 + side * .7;
        s.put(
          'stall',
          side * 4.7,
          z,
          flank,
          yaw: -90 * side,
          color: i.isEven ? _lacquer : '#276761',
        );
        s.put('lantern', side * 3.7, z + 1.9, flank, yaw: side > 0 ? 180 : 0);
        s.put(
          'person',
          side * 3.25,
          z,
          'crowd',
          color: i.isOdd ? '#DEBD84' : '#475D90',
        );
      }
      s.line('route', side * 2.35, -9, side * 2.35, 15, 'crowd');
    }
  },
  'inn_hall': (s) {
    s.room(14, 12, height: 5.6, wall: '#CCA974', floor: '#86593B');
    // 二楼前沿在 z=-3.4，楼梯最后一级齐平台。
    s.box(-1.3, -4.6, 10, .24, 2.4, _wood, y: 2.67);
    s.box(5, -4.6, 2.6, .24, 2.4, _wood, y: 2.67);
    s.prop('interiors_flight', 5.4, -1);
    for (var i = 0; i < 5; i++) {
      s.prop('railing', 2.7 - 2 * i, -3.5, y: 2.91, color: _wood);
    }
    for (final x in [-5.8, -2.6, 1.3, 3.4]) {
      s.box(x, -3.6, .22, 2.67, .22, _wood);
      s.prop('period_standing_lamp', x, -4.4, y: 2.91);
    }
    s.prop('counter', -.5, -3.2, color: _wood);
    s.prop('period_display', -.5, -5.3);
    s.prop('daily_tea_tray', -.5, -3.2, y: 1);
    s.prop('daily_teapot', .15, -3.2, y: 1);
    s.prop('candlestick', -1.18, -3.2, y: 1, color: _brass);
    s.prop('period_apothecary', -2.43, -5.33);
    s.prop('period_armoire', 1.14, -5.31);
    s.put('person', -.82, -4.08, 'crowd', color: '#4A6456');
    s.put('person', -2.78, -1.46, 'crowd', yaw: -64, color: '#703626');
    s.put('person', 4.14, .92, 'crowd', yaw: -120, color: '#385681');
    for (final x in [-4.2, -1.9, .88, 2.85]) {
      s.prop('lantern', x, -3.4, y: 2.038, color: _lacquer);
    }
    for (final (x, z) in [
      (-4.2, -.9),
      (-3.02, 2.67),
      (2.93, -.42),
      (3.6, 3.5),
    ]) {
      s.prop('period_square_table', x, z);
      s.prop('daily_ramen', x, z, y: .84);
      s.prop('daily_chopsticks', x + .22, z, y: .84);
      s.prop('daily_teapot', x - .29, z - .3, y: .84);
      for (final side in _Location.sides) {
        s.prop('period_bench', x, z + side * .95);
      }
    }
  },
  'courtyard': (s) {
    s.floor(18, 21, '#B6AD96');
    s.prop('heritage_residence', 0, -12);
    s.prop('heritage_well', -5.7, -.6);
    s.prop('heritage_moon_gate', 0, 9.7, yaw: 180);
    s.prop('heritage_spirit_screen', 0, 14);
    s.prop('nature_cherry', 4.84, -3.66);
    s.line('road', 0, -8, 0, 9, 'center', width: 3.4, color: '#978D7D');
    s.prop('period_bench', -3.6, -2.72, yaw: 22);
    s.prop('nature_azalea', 3.84, -7.27);
    s.prop('nature_azalea', -4.93, -5.93, scale: 1.28);
    s.prop('nature_stepping_stones', -3.29, 1.41, yaw: 82, scale: .66);
    _teaPair(s, 4.2, 1.7);
    for (final side in _Location.sides) {
      s.prop('heritage_residence', side * 12, 0, yaw: -side * 90);
      s.prop('heritage_garden_wall', side * 5.66, 9.7);
      s.prop('nature_bamboo', side * 6.4, 7);
      s.put('lantern', side * 3.4, -6.9, 'north');
    }
  },
  'army_camp': (s) {
    s.hour = 17;
    s.line('road', 0, -20, 0, 21, 'center', width: 12, color: '#A38A65');
    s.prop('heritage_city_gate', 0, -26);
    for (final side in _Location.sides) {
      s.prop('heritage_city_wall', side * 16.7, -26);
      s.prop('heritage_watchtower', side * 19, -16);
      s.prop('heritage_granary', side * 17, 4);
      s.prop('transit_carriage', side * 6, side * 3, yaw: -side * 24);
      s.prop('transit_carriage', side * 6, side * 3 + 10, yaw: side * 12);
      _spearStand(s, side * 4.2, -11);
      _standard(s, side * 3.44, -6.65, side);
      _standard(s, side * 5.4, -17, side);
      for (final z in [-17.0, -14.8, -12.4, -8.4, -5.56, -2.8]) {
        s.put(
          'person',
          side * 3.08,
          z,
          'crowd',
          yaw: -side * 90,
          color: '#3A4959',
        );
      }
      s.prop('storage_chest', side * 3.55, .25, yaw: 12 * side, color: _wood);
      s.prop(
        'storage_chest',
        side * 3.6,
        1.11,
        yaw: -8 * side,
        color: '#886844',
      );
      s.prop('shield', side * 3.6, 1.18, y: .515, color: _ink);
      for (final z in [-9.0, 0.0, 9.0]) {
        final x = 10.8 * side;
        s.box(x, z, 4, 2.3, 5, '#8F805C');
        s.box(x, z, 4.4, .28, 5.4, '#544F3F', y: 2.3);
        s.box(x, z, 2.8, .48, 5.2, '#746549', y: 2.58);
        s.box(x - side * 2.05, z, .1, 2, 1.4, '#393733');
        s.box(x, z, .12, 2.2, .12, _wood, y: 3.06);
        s.box(x + side * .76, z, 1.4, .75, .1, _lacquer, y: 4.45);
      }
    }
  },
  'throne_hall': (s) {
    s.room(18, 20, height: 7.5, wall: '#672D2B', floor: '#B39F7E');
    s.line('road', 0, -4.8, 0, 10, 'center', width: 3.8, color: _lacquer);
    s.box(0, -7.8, 9, .6, 3.8, '#DBC89A');
    for (final x in [-1.2, 0.0, 1.2]) {
      s.prop('stairs', x, -5.45, color: '#D8C38F');
    }
    s.prop('period_throne', 0, -7.6, y: .6, scale: 1.55);
    s.prop('period_screen', 0, -9, y: .6, scale: 2);
    for (final side in _Location.sides) {
      s.prop('period_standing_lamp', side * 3.3, -7, y: .6, scale: 1.6);
      for (final z in [-5.0, -.5, 4.0, 8.5]) {
        final x = side * 5.8;
        s.prop('column', x, z, scale: 2.25, y: .35, color: _lacquer);
        s.box(x, z, 1.15, .35, 1.15, _brass);
        s.box(x, z, 1.3, .4, 1.3, _brass, y: 7.1);
        s.prop('period_mat', side * 3.3, z, yaw: 180);
        s.put(
          'person',
          side * 3.45,
          z + .84,
          'crowd',
          yaw: 180,
          color: side < 0 ? '#2A5964' : '#883729',
        );
      }
    }
  },
  'magistrate': (s) {
    s.room(14, 14, height: 5, wall: '#D6C4A2', floor: '#9B9C93');
    s.prop('heritage_spirit_screen', 0, -5.8);
    s.prop('period_official_chair', 0, -4.3, scale: 1.25);
    s.prop('period_writing_desk', 0, -3.2, scale: 1.25);
    s.prop('documents', -.4, -3.2, y: 1.0125, color: '#F8E9BA');
    s.box(.44, -3.2, .28, .1, .1, _wood, y: 1.0125);
    s.prop('period_mat', 0, -1.35);
    for (final side in _Location.sides) {
      _spearStand(s, side * 4.3, -4.8);
      s.prop('period_bench', side * 4.9, 3.4, yaw: -side * 90);
      s.prop('period_scroll_rack', side * 5.7, -2.5, yaw: -side * 90);
      s.prop('period_standing_lamp', side * 2.65, -3.4);
      for (final z in [-1.62, .15, 1.92]) {
        s.put(
          'person',
          side * 3,
          z,
          'crowd',
          yaw: -side * 90,
          color: '#344761',
        );
      }
    }
    s.prop('period_square_table', -4.4, -.9);
    s.prop('period_stool', -5.4, -.9);
    s.prop('period_book_case', -4.4, -.9, y: .84);
  },
  'dungeon': (s) {
    s.hour = 17;
    s.room(10, 14, height: 3.8, wall: '#475156', floor: '#6E6C62');
    s.prop('fantasy_archway', 0, -6, scale: .85);
    for (final side in _Location.sides) {
      for (final z in [-2.2, 2.2]) {
        s.prop(
          'interiors_slats',
          side * 2.1,
          z,
          yaw: 90,
          scale: 1.14,
          color: _ink,
        );
        s.prop('period_mat', side * 3.6, z);
      }
      for (final z in [-4.1, 0.0, 4.1]) {
        s.box(side * 3.59, z, 2.63, 3.4, .22, '#383936');
        s.box(side * 2.1, z, .35, 3.7, .35, _wood);
      }
      s.prop('period_standing_lamp', side * 1.9, 5.4);
    }
    s.prop('daily_envelope', -1.85, 1.7, y: .01, yaw: 28);
    s.prop('period_stool', 3.5, 5.6);
  },
  'wedding_hall': (s) {
    s.room(12, 12, height: 4.8, wall: '#AC4736', floor: '#C39162');
    s.line('road', 0, -2.7, 0, 6, 'center', width: 3.2, color: '#BF191B');
    s.prop('period_altar', 0, -4.6);
    s.prop('daily_fruit_bowl', 0, -4.6, y: .97);
    // 红底金边双喜牌，拆成可单独改色的贴金木条。
    s.box(0, -5.8, 2.7, 2.54, .24, _brass, y: 1.42);
    s.box(0, -5.61, 2.54, 2.38, .14, '#BD1A25', y: 1.5);
    for (final side in _Location.sides) {
      final x = side * .58;
      for (final y in [1.75, 2.09, 2.66, 2.97, 3.14, 3.42]) {
        s.box(x, -5.49, y == 3.42 ? 1.06 : .84, .1, .1, _brass, y: y);
      }
      s.box(x, -5.49, .1, .18, .1, _brass, y: 3.24);
      s.box(x, -5.49, .1, .14, .1, _brass, y: 3.52);
      s.box(x, -5.49, 1.14, .1, .1, _brass, y: 2.26);
      for (final edge in _Location.sides) {
        s.box(x + edge * .37, -5.49, .1, .24, .1, _brass, y: 1.85);
        s.box(x + edge * .37, -5.49, .1, .21, .1, _brass, y: 2.76);
        s.box(x + edge * .24, -5.49, .1, .3, .1, _brass, y: 2.36);
      }
    }
    for (final side in _Location.sides) {
      s.prop('candlestick', side * .8, -4.6, y: .97, color: _brass);
      s.prop('period_screen', side * 3.8, -3.2, yaw: -side * 26, scale: 1.28);
      s.prop('period_mat', side * .74, -1.9);
      s.prop('period_official_chair', side * 1.95, -4.35);
      s.prop('period_bench', side * 4.6, 1, yaw: 90);
      s.prop('period_standing_lamp', side * 3.3, 3.8);
      s.box(side * 2.75, -5.65, .65, 4.6, .2, '#82101F');
    }
  },
  'mourning_hall': (s) {
    s.room(12, 12, wall: '#CAD1CE', floor: '#636B6B');
    s.box(0, -5.5, 4, 3.4, .15, _ink);
    s.box(0, -5.35, .64, 1.64, .14, '#E8E3CC', y: 1.3);
    s.prop('period_altar', 0, -4.2);
    s.prop('daily_fruit_bowl', 0, -4.2, y: .97);
    s.box(0, -2.9, 2.55, .68, .84, '#352B28');
    s.box(0, -2.9, 2.7, .16, .96, '#54423D', y: .68);
    for (final side in _Location.sides) {
      s.prop('candlestick', side * .82, -4.2, y: .97, color: '#F0E6D4');
      s.prop('period_mat', side * 1.85, -1);
      s.box(side * 3.5, -5.55, .55, 3.45, .16, '#F4EDDB');
      for (final z in [-3.0, 0.0, 3.0]) {
        s.prop('period_incense', side * 4.1, z);
        s.prop('candlestick', side * 4.1, z, y: .98, color: '#F5E7C3');
      }
    }
    s.prop('daily_envelope', 2.6, -1, y: .01, yaw: 36);
  },
  'study': (s) {
    s.room(10, 10, wall: '#CFD1BA', floor: '#9F7352');
    _wovenMat(s, -.6, -1.78, 2.22, '#40584D');
    _writingDesk(s, -.6, -2.45);
    s.prop('interiors_slats', -.6, -4.65);
    s.prop('period_scroll_rack', -3.8, -4.2);
    s.prop('period_book_case', -1.94, -2.45);
    for (final z in [-3.58, -2.12, -.66, .8]) {
      s.prop('furnishings_bookcase', 2.72, z, yaw: -90, scale: 1.26);
    }
    s.prop('period_screen', -2.95, -1.59, yaw: 30);
    s.prop('period_standing_lamp', -2.34, -3.89);
    _bonsai(s, 1.65, -3.93, 'nature_pine');
    s.prop('period_scroll_rack', -2.51, 1.58, yaw: 81);
    s.prop('period_luohan', -4.1, .3, yaw: 90);
    s.prop('period_kang_table', -4.1, .3, y: .51, yaw: 90, scale: .8);
    s.prop('period_incense', -3.9, 2);
    s.prop('period_standing_lamp', 2.7, 2.24);
    s.prop('period_trunk', 3.7, 3.8);
  },
  'boudoir': (s) {
    s.room(10, 10, wall: '#E5C8B9', floor: '#BA8869');
    s.prop('period_canopy', -3, -3.65);
    s.prop('period_robe_rack', -.7, -4.2);
    s.prop('period_basin', -4.25, -1.95);
    s.prop('period_screen', -2.65, -1.25, yaw: -17);
    s.prop('period_dresser', 2.45, -3.7);
    s.prop('period_drum_stool', 2.45, -2.86);
    s.prop('period_standing_lamp', 3.58, -3.74);
    s.prop('period_qin_table', 3.79, .54, yaw: -90);
    s.prop('daily_envelope', 3.79, .54, y: .68);
    s.prop('period_mat', 2.71, .54, yaw: 90);
    s.prop('period_armoire', -4.14, 2.42, yaw: 90);
    s.prop('period_trunk', -3, 3.46, yaw: -28);
    _wovenMat(s, 1.69, -2.74, 1.64, '#9D5C59');
    _bonsai(s, 1.28, -3.92, 'nature_cherry');
    s.prop('period_incense', -2.67, -.29);
    s.prop('daily_bouquet', -2.67, -.29, y: .98);
  },
  'inn_room': (s) {
    s.room(8, 9, wall: '#C9AC82', floor: '#906448');
    s.prop('period_luohan', -3.25, -2.58, yaw: 90);
    s.prop('period_trunk', -2.05, -3.8);
    s.prop('daily_satchel', -2.05, -3.8, y: .48, yaw: 17);
    s.prop('period_basin', -3.2, -.65);
    s.prop('period_robe_rack', -3.45, 1.1, yaw: 90);
    _teaPair(s, 1.48, -2.68);
    s.prop('period_standing_lamp', 3.4, -3.6);
    s.prop('period_bench', 3.46, .85, yaw: 90);
    s.prop('period_screen', -2.5, 3, yaw: -27);
    s.prop('interiors_slats', .76, -4.19, scale: .9);
    s.prop('period_trunk', 2.5, -.62);
    s.prop('daily_canvas_tote', 2.5, -.62, y: .48);
    s.prop('period_standing_lamp', -2.05, -1.21);
  },
  'apothecary': (s) {
    s.room(12, 11, wall: '#D8CAAD', floor: '#A49477');
    for (var i = -2; i <= 2; i++) {
      s.prop('period_apothecary', i * 1.82, -4.84);
    }
    for (final x in [-3.0, -1.0, 1.0]) {
      s.prop('counter', x, -2.37, color: _wood);
    }
    s.prop('venues_scales', -.52, -2.37, y: 1);
    s.prop('daily_envelope', .37, -2.37, y: 1);
    s.prop('period_book_case', -3.38, -2.37, y: 1);
    s.prop('period_square_table', 3.8, -1);
    s.prop('period_horseshoe', 3.8, -2.1);
    s.prop('period_stool', 3.8, .01);
    s.prop('daily_gaiwan', 3.46, -1.21, y: .84);
    s.prop('period_screen', 2.5, -1.4, yaw: -90);
    s.prop('period_bench', -4.78, 1.85, yaw: 90);
    s.prop('period_display', -5.46, -.73, yaw: 90);
    s.put('person', 1.05, -3.37, 'crowd', color: '#516C69');
    s.put('person', -2.52, -1.58, 'crowd', yaw: 160, color: '#856545');
    s.prop('period_scroll_rack', -3.29, .54);
    _bonsai(s, 2.6, .48, 'nature_bamboo');
  },
  'opera_backstage': (s) {
    s.room(12, 10, wall: '#7B5040', floor: '#A87B58');
    for (final x in [-4.0, -2.0, 0.0]) {
      s.prop('period_dresser', x, -4);
      s.prop('period_stool', x + .16, -3.1);
      s.prop('period_standing_lamp', x + .96, -4);
    }
    s.prop('period_screen', 2.7, -2.5, yaw: -20);
    s.prop('period_armoire', 4.8, -4);
    for (final side in _Location.sides) {
      s.prop('period_robe_rack', side * 3.3, .25, yaw: side * 70);
      s.prop('period_trunk', side * 4.73, 2.35);
      s.prop('period_basin', side * 4.94, .2);
      s.box(side * 3.55, 4.35, 4.55, 3.45, .16, _lacquer);
      s.box(side * 1.45, 4.18, .28, 3.45, .2, '#752339');
    }
    s.prop('daily_envelope', -4.73, 2.35, y: .48);
  },
  'royal_study': (s) {
    s.room(14, 12, height: 4.8, wall: '#3D625B', floor: '#A48156');
    _writingDesk(s, 0, -2.64);
    s.prop('period_screen', 0, -5.15, scale: 1.7);
    for (final side in _Location.sides) {
      s.prop('period_scroll_rack', side * 1.86, -3);
      s.prop('period_display', side * 4.1, -5.35);
      s.prop('period_standing_lamp', side * 2.3, -4.86, scale: 1.3);
      s.prop('column', side * 3.1, -.7, scale: 1.6, color: _lacquer);
      s.prop('period_drum_stool', 4.4, 2 + side * .83);
    }
    s.prop('period_chess', 4.4, 2);
    s.prop('period_luohan', -5.3, 1.55, yaw: 90);
    s.prop('period_incense', -5.2, 3.22);
    s.prop('period_screen', 2.95, 2.33, yaw: -90, scale: 1.23);
  },
  'teahouse': (s) {
    s.room(16, 16, height: 5, wall: '#CFAC79', floor: '#A27148');
    s.prop('interiors_stage', 0, -5.51);
    s.prop('period_writing_desk', 0, -4.2, y: .6);
    s.prop('daily_gaiwan', .61, -4.2, y: 1.41);
    s.prop('book', -.2, -4.2, y: 1.41, color: '#3B4C5B');
    s.prop('stairs', 0, -2.8, color: _wood);
    _wovenMat(s, 0, -.26, 1.86, '#8C4331');
    for (final side in _Location.sides) {
      s.prop('period_standing_lamp', side * 2.31, -4, y: .6);
      s.prop('column', side * 4.78, -3.33, scale: 1.6, color: _lacquer);
      s.prop('period_display', side * 6.42, -7.52, scale: 1.36);
      s.prop('period_standing_lamp', side * 2.16, -2.5);
      s.put('person', side * 4.46, -.92, 'crowd', yaw: 180, color: '#325463');
      s.put('person', side * 3.99, 1.47, 'crowd', yaw: 180, color: '#985036');
      for (final z in [-1.56, 1.25, 4.8]) {
        final x = side * (z > 3 ? 4.8 : 2.81);
        s.prop('period_tea_table', x, z);
        s.prop('period_bench', x, z + .93, yaw: 180);
        s.prop('daily_tea_tray', x, z, y: .72);
        s.prop('daily_gaiwan', x + .24, z + .32, y: .72);
      }
    }
    s.prop('period_screen', -6.47, 3.72, yaw: 70);
    s.prop('period_standing_lamp', 6.4, -4.55);
  },
  'command_tent': (s) {
    s.room(14, 13, wall: '#978364', floor: '#776048', height: 4);
    for (final side in _Location.sides) {
      for (final z in [-5.4, 0.0, 5.4]) {
        s.box(side * 5.7, z, .23, 4, .23, _wood);
      }
      s.box(side * 4.65, 5.7, 4.35, 3.8, .16, '#6D6245');
      _spearStand(s, side * 3.74, -5.57);
      s.prop('period_standing_lamp', side * 3.64, -2.83);
      s.prop('period_folding_seat', side * 2.54, -2.56, yaw: -side * 90);
      s.prop('period_trunk', side * 4.6, 2.8, yaw: 90);
    }
    s.prop('period_official_chair', 0, -4.96);
    _wovenMat(s, 0, -2.45, 2.1, '#6B3629');
    for (final side in _Location.sides) {
      _standard(s, side * 1.27, -5.72, side);
      s.put(
        'person',
        side * 3.3,
        -.6,
        'crowd',
        yaw: -side * 125,
        color: '#334353',
      );
      s.prop('shield', side * 4.6, 2.8, y: .48, yaw: -side * 90, color: _brass);
    }
    s.prop('conference_table', 0, -2.6, color: _wood);
    s.box(0, -2.6, 2.8, .1, 1.04, '#D2B982', y: .75);
    for (var i = -3; i <= 3; i++) {
      s.prop(
        'nature_boulder',
        .33 * i,
        -2.64 + (i.isEven ? .16 : -.1),
        y: .85,
        scale: .12,
      );
    }
    s.box(.93, -2.24, .14, .27, .14, _lacquer, y: .85);
    s.box(-.84, -2.95, .14, .27, .14, '#283D55', y: .85);
  },
  'pleasure_house': (s) {
    s.room(16, 14, height: 5, wall: '#8D4550', floor: '#9D604D');
    s.box(-1.3, -4.8, 7.4, .6, 3.7, _wood);
    s.prop('stairs', -1.3, -2.5, color: _wood);
    s.prop('period_qin_table', -1.3, -4.1, y: .6);
    s.prop('period_mat', -1.3, -5.13, y: .6);
    for (final side in _Location.sides) {
      s.prop(
        'period_screen',
        -1.3 + side * 1.7,
        -5.84,
        y: .6,
        scale: 1.3,
        yaw: -side * 26,
      );
      s.prop('period_standing_lamp', -1.3 + side * 2.9, -3.72, y: .6);
      _teaPair(s, side * 4.6, 1.65);
      s.prop('period_incense', side * 4.6, 4.82);
    }
    s.prop('period_luohan', 5.3, -5.36);
    s.prop('interiors_slats', 4.88, -2.52, scale: 1.18, color: '#672131');
    s.box(6.05, -2.75, .97, 4.6, .2, '#C64252');
  },
  'royal_bedroom': (s) {
    s.room(15, 13, height: 5.6, wall: '#C98971', floor: '#A37856');
    s.prop('period_canopy', 0, -4.68, scale: 1.48);
    _wovenMat(s, 0, -.45, 2.27, '#802942');
    s.box(0, -2.83, 6, .34, .4, _brass, y: 4.09);
    for (final side in _Location.sides) {
      s.box(side * 2.27, -2.83, 1.46, 4.09, .23, '#872F4C');
      for (var i = 0; i < 4; i++) {
        s.box(side * (1.72 + .36 * i), -2.65, .16, 4.09, .13, '#A74052');
      }
      s.box(side * 2.27, -2.53, 1.46, .13, .11, _brass, y: 1.18);
      s.prop('period_incense', side * 1.9, -1.95);
      s.prop('daily_bouquet', side * 1.9, -1.95, y: .98);
      s.prop('period_standing_lamp', side * 2.28, 1.52);
      s.prop('period_standing_lamp', side * 3.54, -2.8, scale: 1.23);
      s.prop('period_armoire', side * 5.6, -5.25, scale: 1.18);
      s.prop('period_screen', side * 3.54, 1.76, yaw: -side * 61, scale: 1.35);
    }
    s.prop('period_dresser', -6.36, 1, yaw: 90);
    s.prop('period_drum_stool', -5.5, 1);
    s.prop('period_luohan', 6.16, 1, yaw: -90);
    s.prop('period_incense', 6.16, 2.73);
    s.prop('period_trunk', -5.15, 4.7);
    s.prop('period_qin_table', -4.8, -1.35);
    s.prop('period_mat', -4.8, -.44);
  },
  'training_yard': (s) {
    s.floor(28, 31, '#BDA27C');
    s.prop('heritage_residence', 0, -13);
    s.prop('heritage_drum_tower', -13, -11);
    s.prop('heritage_belfry', 13, -11);
    for (final side in _Location.sides) {
      s.prop('heritage_gallery', side * 12, 2, yaw: -side * 90);
      _spearStand(s, side * 3.65, -7.5);
      _standard(s, side * 5.72, -7.78, side);
      s.put('person', side * 3.52, -6.35, 'crowd', color: '#474235');
      s.prop('period_bench', side * 8.4, .5, yaw: 90);
      s.prop('period_bench', side * 8.4, 4.5, yaw: 90);
      for (var i = 0; i < 5; i++) {
        final x = side * (i.isEven ? 5.36 : 6.48);
        final z = i * 2.74 - 4.88;
        s.box(x, z, .38, 1.82, .38, _wood);
        s.box(x - side * .48, z, .58, .14, .14, '#936447', y: 1.35);
        s.box(x, z + .43, .14, .14, .48, '#936447', y: .77);
      }
    }
    s.prop('heritage_paifang', 0, 13);
  },
  'tomb': (s) {
    s.room(20, 19, height: 7.8, wall: '#354448', floor: '#57605B');
    s.prop('fantasy_archway', 0, -8.1, scale: 1.4);
    s.box(0, -3.8, 4.4, .33, 2.54, _ink);
    s.box(0, -3.8, 3.3, .94, 1.56, '#6B7772', y: .33);
    s.box(0, -3.8, 3.6, .26, 1.84, '#949584', y: 1.27);
    for (final side in _Location.sides) {
      s.prop('fantasy_obelisk', side * 5.4, -6.9);
      s.prop('fantasy_column', side * 4.5, -.73, yaw: side * 22);
      s.prop('fantasy_column', side * 6.1, 5, yaw: -side * 26, scale: .74);
      s.prop('fantasy_amethyst', side * 8.16, 1.6, scale: .68);
      s.prop('period_incense', side * 2.85, -3.1);
      s.prop('candlestick', side * 2.85, -3.1, y: .98, color: _brass);
    }
    s.prop('fantasy_stalagmites', -7.9, -3.1, scale: .78);
    s.prop('nature_boulder', 7.7, -3.24, scale: 1.14);
  },
  'academy': (s) {
    s.room(14, 16, height: 4.2, wall: '#DAD5B9', floor: '#B58A5C');
    _writingDesk(s, 0, -5.41);
    s.prop('period_screen', 0, -7.31, scale: 1.34);
    for (final side in _Location.sides) {
      s.prop('period_scroll_rack', side * 2.43, -5.76);
      s.prop('period_display', side * 4.9, -7.21);
      for (final x in [side * 2.46, side * 4.91]) {
        for (final z in [-2.42, .38, 3.18, 5.98]) {
          s.prop('period_kang_table', x, z);
          s.prop('period_mat', x, z + .91, yaw: 180);
          s.prop(
            'book',
            x + side * .24,
            z,
            y: .29,
            yaw: 8 * side,
            color: '#375572',
          );
        }
      }
    }
    s.prop('daily_envelope', -2.31, .38, y: .29);
  },
  'bamboo_duel': (s) {
    s.hour = 8;
    s.line('water', -26, -13, 26, -13, 'north', width: 5.7, color: '#437A77');
    s.put('bridge', 0, -13, 'north', yaw: 90, scale: .62);
    s.line('road', 0, -9.9, 0, 22, 'center', width: 6, color: '#9E9778');
    s.prop('heritage_square_pavilion', 0, -22);
    s.prop('nature_waterfall', 16, -17);
    s.prop('nature_fallen_log', -6, -7.3, yaw: -12);
    s.prop('nature_boulder', 5.3, -8.25, yaw: -41);
    for (final side in _Location.sides) {
      s.prop('nature_peak', side * 16, -32);
      s.prop('nature_willow', side * 8, -19.4);
      for (var i = 0; i < 10; i++) {
        final z = i * 3.22 - 5.1;
        final scale = .83 + .27 * s.random.nextDouble();
        s.prop(
          'nature_bamboo',
          side * (4.7 + s.random.nextDouble()),
          z,
          yaw: i * 37.0,
          scale: scale,
        );
        s.prop(
          'nature_bamboo',
          side * 9.1,
          z + 1.4,
          yaw: i * 61.0,
          scale: 1.21,
        );
        s.put('tree', side * 13, z, side < 0 ? 'west' : 'east', scale: 1.8);
        if (i.isEven) {
          s.prop('nature_fern', side * 3.85, z + 1.8, scale: .75);
        }
      }
    }
  },
};
