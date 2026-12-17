// 职责: 组合都市、年代和乡村生活布景，保留中轴演区和侧面机位。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/models/director/stock.dart
part of 'locations.dart';

// 后墙按成品窗的实际宽度留洞，窗外道具可独立移动和替换。
void _windowRoom(
  _Location s,
  double width,
  double depth,
  double windowX, {
  required String wall,
  required String floor,
  bool bay = false,
  double height = 3.6,
}) {
  s.floor(width, depth, floor);
  final rear = -depth / 2 - .1;
  final opening = bay ? 3.6 : 4.0;
  for (final side in _Location.sides) {
    s.box(side * (width / 2 + .1), 0, .2, height, depth, wall);
    final span = (width + .4 - opening) / 2 - side * windowX;
    s.box(windowX + side * (opening + span) / 2, rear, span, height, .2, wall);
  }
  s.box(windowX, rear, opening, height - 3, .2, wall, y: 3);
  s.prop(
    bay ? 'interiors_bay' : 'interiors_sash',
    windowX,
    bay ? rear - .32 : rear,
  );
}

final Map<String, void Function(_Location)> _citySets = {
  'modern_street': (s) {
    // 路口两侧是不同密度的商圈，过街后可接公交追车或沿街跟拍。
    s.line('road', 0, -42, 0, 36, 'center', width: 8);
    for (final side in _Location.sides) {
      final group = side < 0 ? 'west' : 'east';
      s.line('paving', side * 6.5, -42, side * 6.5, 36, group, width: 5);
      s.line('route', side * 7.9, -30, side * 7.9, 26, 'crowd');
      for (final z in [-23.0, -8.0, 9.0, 24.0]) {
        s.prop('urban_avenue_lamp', side * 5.2, z, yaw: -90 * side);
        s.prop('urban_planter', side * 5, z + 2.8, yaw: 90);
      }
      s.prop('urban_signal', side * 4.4, -3 * side, yaw: side > 0 ? 0 : 180);
    }
    s.prop('urban_crossing', 0, 0, yaw: 90);
    s.prop('buildings_cafe', -13.4, -2, yaw: 90);
    s.prop('buildings_walkup', -15.6, 15, yaw: 90);
    s.prop('buildings_office', -18.9, -20, yaw: 90);
    s.prop('buildings_market', 14, -9, yaw: -90);
    s.prop('buildings_cinema', 20, 6, yaw: -90);
    s.prop('buildings_highrise', 19, -25, yaw: -90);
    s.prop('buildings_skybridge', 0, -53);
    s.prop('urban_bus_stop', 5.6, 0, yaw: -90);
    s.prop('urban_newsstand', -5.9, 1, yaw: 90);
    s.prop('transit_city_bus', 2.35, -11);
    s.prop('transit_sedan', -2.2, -13, yaw: 180);
    s.prop('transit_bicycle', -6.1, -3.17);
    s.prop('urban_street_clock', -5.2, -10);
  },
  'living_room': (s) {
    s.hour = 16;
    _windowRoom(s, 9, 8, -1, wall: '#E8DAC8', floor: '#B69070', bay: true);
    s.prop('nature_cherry', -4, -9);
    s.prop('buildings_terrace', -2.4, -21);
    s.prop('furnishings_sectional', -3.08, -.8, yaw: 90);
    s.prop('furnishings_wingback', -2.4, 1.55, yaw: 132);
    s.prop('furnishings_nesting_tables', -1.52, -.68);
    s.prop('daily_photo_frame', -1.74, -.7, y: .519);
    s.prop('furnishings_media_unit', 3.98, -.6, yaw: -90);
    s.prop('television', 3.98, -.6, yaw: -90, y: .476, color: '#283742');
    s.prop('furnishings_dresser', 1.75, -3.48);
    s.prop('door_leaf', 3.3, -3.76, color: '#684136');
    s.prop('furnishings_coat_tree', 3.94, -3.18);
    s.prop('suitcase', 2.65, -2.54, yaw: 24, color: '#C75636');
    s.prop('floor_lamp', -3.65, -2.81, color: '#D9AA63');
    s.prop('furnishings_chandelier', -.8, -.8, y: 2.96);
    s.prop('nature_fern', 3.4, 2.68);
    // 地毯与几上的合照连接离开和挽留两组表演区。
    s.line(
      'road',
      -.96,
      -1.95,
      -.96,
      2.36,
      'center',
      width: 4.56,
      color: '#6E8E93',
    );
    s.prop('furnishings_pouf', 1.51, 1.36);
    s.prop('daily_teddy', 1.48, .86);
    s.prop('furnishings_speaker', 3.95, .72, yaw: -90);
    s.prop('furnishings_speaker', 3.95, -1.96, yaw: -90);
    s.prop('furnishings_ladder_shelf', -3.78, -3.61);
    s.prop('daily_bouquet', 1.54, -3.46, y: 1.214);
    s.prop('daily_handbag', 1.94, -3.47, y: 1.214);
    s.prop('daily_duffel', 2.06, -2.41, yaw: 12);
    s.prop('furnishings_wall_clock', 1.67, -3.88, y: 2.02, scale: 1.37);
    for (final side in _Location.sides) {
      s.box(-1 + side * 1.82, -3.8, .38, 2.94, .18, '#3E6170');
      s.box(-1 + side * 1.58, -3.83, .1, 2.94, .16, '#D3A462');
    }
    s.box(-1, -3.8, 4.1, .12, .22, '#624234', y: 2.95);
  },
  'cafe': (s) {
    s.hour = 15;
    s.room(10, 9, wall: '#B6CCC1', floor: '#B2865A');
    s.box(-1.05, -2.7, 3.8, .94, .88, '#604134');
    s.prop('venues_espresso_machine', -2.3, -2.7, y: .94);
    s.prop('venues_coffee_grinder', -1.52, -2.7, y: .94);
    s.prop('venues_syrups', -.85, -2.92, y: .94);
    s.prop('venues_register', .45, -2.7, y: .94);
    s.prop('venues_pastry_case', 1.62, -2.7);
    s.prop('venues_menu_board', 2.98, -2.2, yaw: -25);
    s.prop('interiors_slats', -1.2, -4.22);
    s.prop('furnishings_wall_clock', 1.4, -4.31, y: 1.94);
    for (final side in _Location.sides) {
      final x = side * 2.55;
      s.prop('furnishings_pedestal_table', x, .7);
      s.prop('furnishings_pendant', x, .7, y: 2.8);
      s.prop('interiors_sash', side * 4.63, 1, yaw: -90 * side);
      for (final end in _Location.sides) {
        s.prop('venues_cafe_stool', x, .7 + end * .84);
        s.prop('cup', x, .7 + end * .24, y: .741, color: '#FFEDD2');
      }
    }
    s.prop('daily_ring_case', -2.3, .7, y: .741);
    s.prop('daily_laptop', 2.52, .7, y: .741);
    s.prop('nature_fern', 3.41, 3.46);
    // 点单台边安排候餐位，两侧卡座和柜后员工均可从中轴观察。
    s.box(-1.05, -2.2, 3.79, .14, .12, '#DEAE67', y: .73);
    s.prop('venues_chalkboard', -1.2, -3.95, y: 1.52, scale: .82);
    s.put('person', -.71, -3.51, 'crowd', color: '#397162');
    s.prop('daily_bubble_tea', -.98, -2.48, y: .94);
    s.prop('daily_paper_bag', -.3, -2.54, y: .94);
    s.prop('furnishings_bar_stool', -1.7, -1.48, yaw: 180);
    s.prop('nature_bamboo', 3.93, -3.51, scale: .53);
    s.prop('nature_fern', -3.73, -3.49);
    s.prop('furnishings_coat_tree', -2.2, 2.54);
    s.prop('daily_canvas_tote', -1.91, 1.41);
    for (final side in _Location.sides) {
      s.prop('booth_seat', 3.74 * side, .7, yaw: -90 * side, color: '#246B61');
      s.prop('furnishings_pendant', 1.2 * side, -2.3, y: 2.31, scale: 1.61);
      s.prop('furnishings_bookcase', 4.42 * side, -1.82, yaw: -90 * side);
    }
  },
  'classroom': (s) {
    s.hour = 9;
    s.room(10, 11, wall: '#E5E6DA', floor: '#ACB5AC');
    s.prop('venues_chalkboard', 0, -5.22, y: 1);
    s.prop('furnishings_wall_clock', 0, -5.31, y: 2.61);
    s.prop('venues_teachers_desk', 0, -3.62);
    s.prop('venues_globe', -.51, -3.68, y: .854);
    s.prop('venues_school_bell', .57, -3.65, y: .854);
    s.prop('venues_lockers', 3.74, -4.99);
    s.prop('door_leaf', -3.45, -5.27, color: '#497669');
    for (final side in _Location.sides) {
      for (final z in [-1.0, .65, 2.3, 3.95]) {
        for (final offset in [1.6, 2.58]) {
          final x = side * offset;
          s.prop('school_desk', x, z, yaw: 180, color: '#CA935A');
          s.prop('venues_student_chair', x, z + .55, yaw: 180);
        }
      }
    }
    s.prop('daily_envelope', -1.6, .65, y: .75);
    s.prop('daily_backpack', -1.02, 1.18);
    s.prop('book', 1.6, -1, y: .75, color: '#3A6172');
    s.prop('interiors_sash', 4.63, -1.4, yaw: -90);
    s.prop('interiors_sash', 4.63, 2.7, yaw: -90);
  },
  'chapel': (s) {
    s.room(12, 18, wall: '#FFF0D7', floor: '#B2825C', height: 6);
    s.line('road', 0, -6.2, 0, 9, 'center', width: 2.58, color: '#A62E44');
    s.box(0, -8.89, 2.35, 5.8, .12, '#376C85');
    for (final side in _Location.sides) {
      s.box(side * 1.09, -8.77, .1, 5.8, .1, '#E6C467');
      s.prop('nature_azalea', side * 1.74, -7.24, scale: .86);
      s.prop('nature_cypress', side * 4.83, -6.54, scale: .83);
      for (final z in [-4.4, -.86, 2.88, 6.55]) {
        s.prop('column', side * 5.52, z, scale: 1.94, color: '#F3DEB7');
      }
      for (final z in [-3.86, 1.03, 5.22]) {
        s.box(side * 1.52, z, .42, .95, .42, '#FAEAD2');
        s.prop('daily_bouquet', side * 1.52, z, y: .95, scale: 1.73);
      }
      s.put(
        'person',
        side * 3.74,
        -3.95,
        'crowd',
        color: side < 0 ? '#314867' : '#C46B85',
      );
      s.put('person', side * 2.17, -.84, 'crowd', color: '#587C74');
    }
    s.box(0, -8.69, .23, 2.72, .16, '#E6C467', y: 2.44);
    s.box(0, -8.51, 1.65, .22, .2, '#E6C467', y: 4.1);
    s.prop('table', 0, -6.8, color: '#F8F2E4');
    s.prop('daily_bouquet', 0, -6.8, y: .75);
    s.prop('venues_lectern', 2.66, -6, yaw: -20);
    for (final side in _Location.sides) {
      s.prop('candlestick', side * .55, -6.8, y: .75, color: '#CCA253');
      s.prop('interiors_arch', side * 3.42, -8.58, scale: 1.23);
      for (final z in [-2.0, .1, 2.2, 4.3, 6.4]) {
        for (final offset in [2.42, 4.04]) {
          s.prop('bench', side * offset, z, yaw: 180, color: '#71432D');
          s.box(side * offset, z + .26, 1.5, .63, .12, '#633624', y: .32);
        }
        s.prop('nature_daisies', side * 1.57, z - .52, scale: .74);
      }
      for (final z in [-4.0, 0.0, 4.0]) {
        s.prop('furnishings_chandelier', side * 2.8, z, y: 4.72, scale: 2);
      }
    }
  },
  'convenience_store': (s) {
    s.room(10, 11, wall: '#D1E7EB', floor: '#D2CDC2');
    for (final x in [-3.5, -2.55, -1.6, -.65]) {
      s.prop('furnishings_glass_case', x, -5.05);
    }
    // 用不同颜色的整排包装与散装饮料混排。端架朝向来客，长架朝向过道。
    const packs = ['#E45031', '#F6BA29', '#47AD8A', '#4B92CE', '#CA4857'];
    const shelves = [.05, .485, .925, 1.365];
    for (final side in _Location.sides) {
      final x = side * 1.95;
      s.box(x, -1.42, .41, .23, 2.76, '#1E7061', y: 1.8);
      for (final (index, z) in [-2.36, -1.44, -.52].indexed) {
        s.prop('open_shelf', x, z, yaw: -90 * side, color: '#FAF2C8');
        for (final (row, y) in shelves.indexed) {
          final tint = packs[(index + row) % packs.length];
          s.box(x, z - .17, .26, .31, .42, tint, y: y);
          if (row.isEven) {
            s.prop('daily_carton', x, z + .22, y: y, scale: 1.53);
          } else {
            s.box(
              x,
              z + .23,
              .27,
              .21,
              .29,
              packs[(index + row + 1) % packs.length],
              y: y,
            );
          }
        }
      }
      s.prop('open_shelf', x, .18, color: '#E4B153');
      s.box(x, .18, .9, .22, .37, '#BA3245', y: 1.8);
      for (final (row, y) in shelves.indexed) {
        for (final i in [-1, 0, 1]) {
          final xx = x + i * .26;
          if (row == 2) {
            s.prop('daily_bubble_tea', xx, .18, y: y, scale: 1.54);
          } else {
            s.box(
              xx,
              .18,
              .21,
              .32,
              .25,
              packs[(row + i + 1) % packs.length],
              y: y,
            );
            s.box(xx, .36, .16, .1, .1, '#FFF3C4', y: y + .12);
          }
        }
      }
      s.box(side * 4.87, 0, .14, .25, 10.5, '#128575', y: 2.4);
    }
    s.box(0, -5.41, 9.7, .25, .16, '#128575', y: 2.4);
    s.box(0, -5.41, 9.7, .11, .16, '#F09B2F', y: 2.79);
    s.put('person', -1.1, -3.92, 'crowd', color: '#3869AC');
    s.put('person', 3.08, 3.43, 'crowd', color: '#D25A28');
    s.box(3.22, 2.68, 2.48, .96, .83, '#28796D');
    s.prop('venues_register', 2.55, 2.68, y: .96, yaw: 180);
    s.prop('daily_paper_bag', 3.65, 2.68, y: .96);
    s.prop('venues_menu_board', -2.91, 3.34, yaw: 30);
    s.prop('interiors_sliding', 2.35, -5.2);
  },
  'bar': (s) {
    s.hour = 17;
    s.room(12, 10, wall: '#364058', floor: '#603F37');
    s.box(-1, -2.86, 6, 1.1, .86, '#723C27');
    s.box(-3.56, -1.25, .88, 1.1, 2.35, '#723C27');
    for (final x in [-2.6, -1.38, -.16, 1.06]) {
      s.prop('furnishings_bar_stool', x, -1.88, yaw: 180);
      s.prop('daily_flute', x, -2.69, y: 1.1);
      s.prop('furnishings_pendant', x, -2.86, y: 2.8);
    }
    for (final y in [1.5, 2.2]) {
      s.box(-1, -4.61, 4, .1, .38, '#BB8A51', y: y);
      for (var i = -4; i <= 4; i++) {
        s.prop('daily_wine_bottle', -1 + i * .39, -4.61, y: y + .1);
      }
    }
    for (final z in [-1.8, 2.4]) {
      s.prop('booth_seat', 5.33, z, yaw: -90, color: '#8D3048');
      s.prop('dining_table', 4.24, z, yaw: 90, color: '#B67B4A');
      s.prop('booth_seat', 3.16, z, yaw: 90, color: '#8D3048');
    }
    s.prop('daily_briefcase', 4.24, 2.4, y: .75);
    s.prop('venues_microphone', -3, 2.17, yaw: 58);
    s.prop('furnishings_speaker', -4.26, 2.7);
  },
  'republican_lounge': (s) {
    s.room(11, 9, wall: '#798776', floor: '#986443', height: 4);
    s.prop('interiors_hearth', -.6, -3.83);
    s.prop('furnishings_wall_clock', -.6, -4.3, y: 1.93, scale: 1.6);
    s.prop('period_screen', 2.76, -2.42, yaw: -28, scale: 1.2);
    s.prop('furnishings_coat_tree', 4.29, -3.65);
    s.prop('period_display', -3.53, -4.07);
    s.prop('period_luohan', -3.43, -.6, yaw: 90);
    s.prop('period_tea_table', -2.07, -.6);
    s.prop('daily_gaiwan', -2.39, -.64, y: .72);
    s.prop('furnishings_wingback', -1.92, -1.89, yaw: -14);
    s.prop('furnishings_wingback', -1.89, .66, yaw: 198);
    s.prop('period_standing_lamp', -4.12, 1.32);
    s.prop('furnishings_console', 4.98, .9, yaw: -90);
    s.prop('daily_landline', 4.98, .9, yaw: -90, y: .85);
    s.prop('furnishings_chandelier', 0, -.84, y: 3.12, scale: 1.4);
  },
  'salon': (s) {
    s.room(9, 9, wall: '#F2DCCB', floor: '#B6A597');
    for (final x in [-2.63, 0.0, 2.63]) {
      s.prop('furnishings_vanity', x, -4.02, scale: 1.16);
      s.prop('furnishings_task_chair', x, -2.8, yaw: 180);
      s.prop('furnishings_pendant', x, -3.66, y: 2.8);
      s.prop('daily_perfume', x - .38, -3.9, y: .906);
    }
    s.prop('service_trolley', 1.28, -2.54, color: '#545D65');
    s.prop('furnishings_cheval_mirror', -3.67, -.61, yaw: 70);
    s.prop('interiors_vanity', 3.87, -.35, yaw: -90);
    s.prop('furnishings_ladder_shelf', 3.95, 1.12, yaw: -90);
    s.prop('venues_waiting_seats', -3.88, 2.1, yaw: 90);
    s.prop('furnishings_garment_rail', 3.86, 2.94, yaw: -90);
  },
  'hotel_room': (s) {
    s.hour = 8;
    _windowRoom(s, 9, 9, 1.8, wall: '#DFCEB3', floor: '#687684', bay: true);
    s.prop('nature_palm', 4, -11);
    s.prop('buildings_lighthouse', 1, -24);
    s.line('water', -25, -16, 25, -16, 'north', width: 6);
    s.prop('interiors_slats', -1.92, -4.22);
    s.prop('double_bed', -1.92, -2.96, color: '#F8F0E0');
    for (final x in [-3.27, -.57]) {
      s.prop('furnishings_nightstand', x, -3.84);
      s.prop('furnishings_bedside_lamp', x, -3.84, y: .54);
    }
    s.prop('furnishings_chaise', 3.25, -1.66, yaw: -70);
    s.prop('venues_luggage_rack', 2.04, .68);
    s.prop('daily_duffel', 2.04, .68, y: .523);
    s.prop('suitcase', 2.93, .62, color: '#5E3640');
    s.prop('furnishings_console', 4.05, .88, yaw: -90);
    s.prop('daily_passport', 4.03, .69, y: .85);
    s.prop('wardrobe', -3.88, 2.8, yaw: 90, color: '#64473E');
    s.prop('interiors_vanity', 3.9, 3.14, yaw: -90);
    s.prop('interiors_slats', 2.66, 3, yaw: 90, scale: .88);
  },
  'banquet': (s) {
    s.room(12, 10, wall: '#EDCEA3', floor: '#90402E', height: 4);
    s.prop('interiors_wainscot', 0, -4.66);
    s.prop('conference_table', 0, -2.53, color: '#F9E6C5');
    for (final x in [-1.0, 0.0, 1.0]) {
      s.prop('period_horseshoe', x, -3.65);
      if (x != 0) {
        s.prop('period_horseshoe', x, -1.4, yaw: 180);
      }
      for (final side in _Location.sides) {
        s.prop('daily_plate', x, -2.53 + side * .36, y: .75);
        s.prop('daily_flute', x + .26, -2.53 + side * .4, y: .75);
      }
    }
    s.prop('venues_cloche', 0, -2.53, y: .75, scale: .86);
    s.prop('daily_wine_bottle', 1, -2.53, y: .75);
    s.prop('furnishings_chandelier', 0, -2.5, y: 2.79, scale: 1.9);
    for (final side in _Location.sides) {
      s.prop('period_screen', 3.83 * side, -2.88, yaw: -40 * side);
      s.prop('period_display', 5.52 * side, -.62, yaw: -90 * side);
    }
    s.prop('service_trolley', -3, .53, color: '#BD9049');
    s.prop('furnishings_coat_tree', 4.27, 2.81);
  },
  'bedroom': (s) {
    _windowRoom(s, 8, 8, -.92, wall: '#E5CED3', floor: '#D8BA9A');
    s.prop('nature_birch', -2.8, -7.5);
    s.prop('nature_hedge', -.67, -10);
    s.prop('double_bed', -.86, -2.32, color: '#FAF0E7');
    s.prop('furnishings_nightstand', -2.22, -3.14);
    s.prop('furnishings_bedside_lamp', -2.22, -3.14, y: .54);
    s.prop('furnishings_crib', 1.46, -2.84, yaw: 90);
    s.prop('furnishings_rocker', 2.91, -2.54, yaw: -18);
    s.prop('daily_teddy', 2.2, -1.24);
    s.prop('furnishings_vanity', -3.52, -.2, yaw: 90);
    s.prop('daily_envelope', -3.48, -.5, y: .781);
    s.prop('furnishings_pouf', -2.57, -.2);
    s.prop('furnishings_dresser', 3.39, .49, yaw: -90);
    s.prop('furnishings_garment_rail', 3.44, 2.64, yaw: -90);
    s.prop('nature_fern', -2.84, 2.74);
  },
  'karaoke': (s) {
    s.hour = 17;
    s.room(10, 9, wall: '#302642', floor: '#342F4B');
    s.box(0, -4.18, 4.56, 2.48, .16, '#713984', y: .56);
    s.box(0, -4.02, 4.2, 2.12, .16, '#253759', y: .74);
    for (final side in _Location.sides) {
      s.prop('furnishings_speaker', 2.96 * side, -3.74, scale: 1.52);
      s.prop('venues_spotlight', 3.76 * side, -3.83, yaw: -32 * side);
      s.prop(
        'sofa',
        3.84 * side,
        .38,
        yaw: -90 * side,
        scale: 1.34,
        color: '#86375C',
      );
      s.prop(
        'coffee_table',
        2.53 * side,
        .38,
        yaw: 90,
        scale: 1.28,
        color: '#B49AC6',
      );
      s.prop('daily_soda_can', 2.53 * side, .72, y: .538);
      s.prop('furnishings_pouf', 3.54 * side, 2.53);
      for (final z in [-2.0, 0.0, 2.0]) {
        s.box(side * 4.75, z, .12, 3.55, .16, '#D9629E');
      }
    }
    s.prop('venues_microphone', -.48, -1.84);
    s.prop('daily_birthday_cake', 2.53, .17, y: .538);
    s.prop('daily_gift', -2.53, .17, y: .538);
    s.prop('furnishings_standing_desk', -3.38, -2.04);
    s.prop('venues_mixing_desk', -3.38, -2.04, y: 1.08);
  },
  'eighties_home': (s) {
    s.hour = 16;
    _windowRoom(
      s,
      8.4,
      8,
      -.46,
      wall: '#DBDBC4',
      floor: '#8D8D7C',
      height: 3.2,
    );
    s.prop('nature_sunflower', -1.48, -6.2);
    s.prop('buildings_factory', 1, -21);
    for (final side in _Location.sides) {
      s.box(side * 3.98, 0, .12, 1.02, 7.6, '#629482');
    }
    s.prop('furnishings_console', -.43, -3.07);
    s.prop('furnishings_radiogram', -.63, -3.07, y: .85);
    s.prop('daily_alarm', -.02, -3.04, y: .85);
    s.prop('furnishings_fan', 1.06, -2.94);
    s.prop('period_armoire', -3.13, -3.29);
    s.prop('period_square_table', -2.27, -.64);
    s.prop('period_bench', -3.25, -.64, yaw: 90);
    s.prop('period_stool', -2.12, .43);
    s.prop('daily_envelope', -2.05, -.44, y: .84);
    s.prop('daily_teapot', -2.49, -.96, y: .84);
    s.prop('furnishings_bunk_bed', 3.05, -1.63);
    s.prop('period_trunk', 3.41, .69, yaw: -90);
    s.prop('transit_bicycle', -3.46, 2.64);
    s.prop('furnishings_pendant', -2.27, -.64, y: 2.3);
    s.prop('daily_satchel', 2.86, 1.68);
  },
  'kitchen': (s) {
    s.room(9, 9, wall: '#F1EBDA', floor: '#C5C6BB');
    s.prop('interiors_galley', -.08, -3.88);
    s.prop('interiors_range', 2.4, -3.88);
    s.prop('daily_skillet', 2.4, -3.88, y: .94);
    s.prop('refrigerator', -2.54, -3.85, color: '#ABC4C3');
    s.prop('interiors_island', -.31, -1.74);
    s.prop('daily_ramen', .36, -1.65, y: .95);
    s.prop('daily_chopsticks', .59, -1.65, y: .95);
    s.prop('daily_fruit_bowl', -1.11, -1.78, y: .95);
    for (final x in [-1.1, .52]) {
      s.prop('furnishings_pendant', x, -1.74, y: 2.8);
    }
    s.prop('interiors_sash', 4.13, .88, yaw: -90);
    s.prop('dining_table', 2.9, .8, yaw: 90, color: '#AF774D');
    s.prop('chair', 2.9, -.37, color: '#708568');
    s.prop('chair', 2.9, 1.97, yaw: 180, color: '#708568');
    s.prop('daily_plate', 2.9, .42, y: .75);
    s.prop('daily_plate', 2.9, 1.18, y: .75);
    s.prop('interiors_laundry', -3.8, .84, yaw: 90);
    s.prop('interiors_sliding', -4.16, -1.72, yaw: 90);
  },
  'vintage_cafe': (s) {
    s.hour = 8;
    _windowRoom(
      s,
      11,
      10,
      -.8,
      wall: '#436058',
      floor: '#AD7952',
      height: 4,
      bay: true,
    );
    s.prop('urban_gas_lamp', -2.38, -7.32);
    s.prop('transit_rickshaw', .68, -9.4, yaw: -90);
    s.prop('heritage_shop', -1, -15);
    s.prop('furnishings_record_cabinet', 2.51, -4.5);
    s.prop('furnishings_coat_tree', 4.56, -4.25);
    s.prop('period_screen', -3.9, -3.51, yaw: 30);
    s.prop('furnishings_pedestal_table', -.88, -2.54);
    s.prop('furnishings_wingback', -1.98, -2.54, yaw: 90);
    s.prop('furnishings_wingback', .22, -2.54, yaw: -90);
    s.prop('daily_envelope', -.74, -2.3, y: .741);
    s.prop('daily_moka', -1.04, -2.67, y: .741);
    s.prop('cup', -.64, -2.7, y: .741, color: '#F0E4CA');
    s.prop('furnishings_chandelier', -.88, -2.54, y: 3.05, scale: 1.5);
    s.prop('interiors_slats', 2.7, -1.55, yaw: 90, scale: .9);
    s.prop('period_standing_lamp', 2.73, .49);
    s.prop('period_tea_table', -3.12, 1.24);
    s.prop('period_horseshoe', -3.12, .22);
    s.prop('period_horseshoe', -3.12, 2.26, yaw: 180);
    s.prop('daily_fedora', -3.12, 1.24, y: .72);
    s.prop('furnishings_reading_bench', 4.88, 1.81, yaw: -90);
  },
  'hotel_corridor': (s) {
    s.room(5.4, 19, wall: '#E8D6B3', floor: '#653B49', height: 3.2);
    s.prop('interiors_elevator', 0, -8.16);
    for (final side in _Location.sides) {
      s.prop('nature_aloe', side * 1.84, -7.99, scale: .78);
      for (final z in [-5.6, -1.4, 2.8, 7.0]) {
        s.prop('door_leaf', side * 2.4, z, yaw: -90 * side, color: '#5C3F36');
        s.prop('doorframe', side * 2.27, z, yaw: -90 * side, color: '#AC894F');
        s.prop(
          'furnishings_sconce',
          side * 2.41,
          z + 1.21,
          yaw: -90 * side,
          y: 1.72,
        );
      }
    }
    s.prop('venues_linen_cart', -1.61, -3.31, yaw: 90);
    s.prop('venues_luggage_cart', 1.57, 1.12, yaw: -90);
    s.prop('venues_door_hanger', 2.18, -1.11, yaw: -90, y: .89);
    s.prop('suitcase', -1.76, 4.32, color: '#D8B050');
  },
  'mansion': (s) {
    s.room(13, 12, wall: '#475053', floor: '#7D513A', height: 4.8);
    s.prop('interiors_wainscot', 0, -5.66, scale: 1.45);
    s.prop('furnishings_wingback', 0, -4.5);
    s.prop('furnishings_executive_desk', 0, -3.34, yaw: 180, scale: 1.14);
    s.prop('daily_landline', -.73, -3.3, y: .872, yaw: 180);
    s.prop('documents', .22, -3.42, y: .872, color: '#F0DDC3');
    s.prop('furnishings_task_light', .77, -3.22, y: .872);
    s.prop('furnishings_chandelier', 0, -2, scale: 1.85, y: 3.64);
    for (final side in _Location.sides) {
      s.prop('period_screen', side * 3.79, -3.83, yaw: -32 * side, scale: 1.34);
      s.prop('period_standing_lamp', side * 2.34, -2.47);
      s.prop('interiors_arch', side * 6, -.25, yaw: -90 * side);
      for (final z in [-.86, .88, 2.62]) {
        s.prop('period_official_chair', side * 3.67, z, yaw: -90 * side);
      }
      s.prop('period_tea_table', side * 2.36, .88);
      s.prop('daily_gaiwan', side * 2.56, .88, y: .72);
    }
    s.prop('daily_briefcase', 3.24, 3.72);
  },
  'ballroom': (s) {
    s.hour = 17;
    s.room(18, 16, wall: '#653948', floor: '#C08E61', height: 6.4);
    s.prop('interiors_stage', 0, -5.47);
    s.line('road', 0, -2.97, 0, 6.7, 'center', width: 7.54, color: '#8C4A31');
    // 舞区镶边拼花嵌入地板，露出的厚度不阻断演员寻路。
    for (final i in [-2, -1, 0, 1, 2]) {
      for (final j in [-1, 0, 1, 2]) {
        s.box(
          i * 1.34,
          j * 1.34 + .46,
          .9,
          .1,
          .9,
          '#D8A367',
          y: -.072,
          yaw: 45,
        );
      }
    }
    s.box(0, -7.29, 3.56, 3.23, .12, '#623449', y: .61);
    for (final i in [-2, -1, 0, 1, 2]) {
      s.box(i * .52, -7.14, .25, 2.56 - i.abs() * .62, .14, '#E5BA72', y: .61);
    }
    s.prop('venues_microphone', 0, -4.63, y: .6);
    s.prop('furnishings_record_cabinet', -1.49, -5.49, y: .6, scale: 1.48);
    s.prop('furnishings_bar_stool', 1.28, -4.93, y: .6);
    s.prop('stairs', 0, -2.72, color: '#DCA872');
    for (final side in _Location.sides) {
      s.prop('column', 4.43 * side, .3, scale: 1.97, color: '#BB8D5F');
      s.put('person', side * 3.64, -.57, 'crowd', color: '#28485B');
      s.put('person', side * 3.16, -1.24, 'crowd', color: '#CA4C5A');
      s.prop('furnishings_pedestal_table', side * 3.39, 2.17);
      s.prop('daily_flute', side * 3.28, 2.17, y: .741);
      s.prop('daily_wine_bottle', side * 3.54, 2.1, y: .741);
      s.prop('furnishings_wingback', side * 3.96, 3.26, yaw: -140 * side);
    }
    for (final side in _Location.sides) {
      s.prop('furnishings_speaker', side * 4.61, -3.94, scale: 1.5);
      s.prop('venues_spotlight', side * 4.68, -2.94, yaw: -34 * side);
      s.prop('interiors_arch', 6.48 * side, -7.49, scale: 1.14);
      for (final z in [-1.6, 2.0, 5.6]) {
        final x = side * 6.59;
        s.prop('furnishings_pedestal_table', x, z);
        s.prop('daily_flute', x, z, y: .741);
        s.prop('furnishings_wingback', x, z - 1.13, yaw: -18 * side);
        s.prop('furnishings_wingback', x, z + 1.13, yaw: 198 * side);
      }
      for (final z in [-3.0, 3.0]) {
        s.prop('furnishings_chandelier', 3.6 * side, z, scale: 2.62, y: 4.75);
      }
    }
  },
  'photo_studio': (s) {
    s.room(10, 10, wall: '#565760', floor: '#A8A2A4', height: 4);
    s.box(0, -4.53, 5.16, 3.6, .12, '#E1B69E');
    s.prop('furnishings_reading_bench', -.61, -2.92);
    s.prop('daily_bouquet', -.86, -2.92, y: .47);
    for (final side in _Location.sides) {
      s.prop('venues_softbox', 2.77 * side, -.37, yaw: -138 * side);
    }
    s.prop('venues_studio_camera', -1.68, 2.71, yaw: 164);
    s.prop('venues_director_chair', -3.62, 2.66, yaw: 142);
    s.prop('furnishings_garment_rail', 3.52, -2.45, yaw: -70);
    s.prop('daily_handbag', 4.02, -3.89);
    s.prop('furnishings_cheval_mirror', -3.97, -3.42, yaw: 48);
    s.prop('furnishings_vanity', 4.52, 2.13, yaw: -90);
    s.prop('daily_camera', 4.45, 2.23, y: .781, yaw: -90);
    s.prop('furnishings_pouf', 3.57, 2.13);
  },
  'tatami': (s) {
    s.room(9, 8, wall: '#D8CEB3', floor: '#BEB985', height: 3.2);
    for (final side in _Location.sides) {
      s.prop('interiors_sliding', side * 2, -3.71);
      s.prop('interiors_slats', side * 4.22, -1.25, yaw: -90 * side);
      s.prop('period_mat', side * 1.15, -1.83, yaw: -90 * side);
      s.prop('period_standing_lamp', side * 3.36, -2.89, scale: .72);
    }
    s.prop('period_kang_table', 0, -1.83);
    s.prop('daily_tea_tray', -.18, -1.83, y: .29);
    s.prop('daily_teapot', .24, -1.83, y: .29);
    s.prop('furnishings_pendant', 0, -1.83, y: 2.4);
    s.prop('period_screen', -2.63, .54, yaw: 25);
    s.prop('period_trunk', -3.53, 2.38, yaw: 90);
    s.prop('period_chess', 2.97, 1.55);
    s.prop('period_drum_stool', 2.97, .65);
    s.prop('period_drum_stool', 2.97, 2.45);
    s.prop('nature_bamboo', 3.67, 3.24, scale: .36);
  },
  'village_feast': (s) {
    s.hour = 10;
    // 八仙桌沿两侧摆开，主桌与巷口留空，迎亲队伍可从井边转入席间。
    s.floor(30, 26, '#C5AE86');
    s.line('road', 0, -10, 0, 16, 'center', width: 3.26, color: '#B63525');
    s.prop('heritage_residence', 0, -14.5);
    s.prop('heritage_cottage', 11, -13.6, yaw: -15);
    s.prop('heritage_granary', -11, -14);
    s.prop('heritage_well', -8.7, -3.83);
    s.prop('nature_willow', -13.77, -5.93);
    s.prop('transit_pickup', 10.38, 3.82, yaw: -32);
    s.prop('transit_bicycle', -7.2, 3.35);
    for (final side in _Location.sides) {
      s.box(1.85 * side, -6.75, .24, 3.35, .24, '#8B2419', y: .3);
      s.box(1.85 * side, -6.75, .48, .3, .48, '#DBA444');
      s.prop('nature_azalea', 2.83 * side, -7.81);
      s.put('person', side * 2.23, -2.31, 'crowd', color: '#D73529');
      s.put('person', side * 3.18, -2.11, 'crowd', color: '#314661');
      s.put('person', side * 2.19, .84, 'crowd', color: '#318574');
      s.prop('period_trunk', side * 2.07, -5.34);
      s.prop('daily_gift', side * 2.22, -5.34, y: .48, scale: 1.57);
      s.prop('daily_gift', side * 1.77, -5.34, y: .48);
      s.prop('nature_cherry', side * 8.36, -7.52, scale: .64);
    }
    s.box(0, -6.75, 4.59, .31, .33, '#C8222B', y: 3.65);
    for (var i = -3; i <= 3; i++) {
      s.prop('lantern', i * .485, -6.75, y: 2.89, scale: 1.2, color: '#F44221');
    }
    for (final side in _Location.sides) {
      final x = side * 3.46;
      for (final z in [-4.5, .0, 4.5]) {
        s.prop('period_square_table', x, z);
        s.prop('period_bench', x, z - .96);
        s.prop('period_bench', x, z + .96);
        s.prop('period_stool', x + side * .92, z);
        s.prop('daily_fruit_bowl', x, z, y: .84);
        s.prop('daily_plate', x + .34, z + .34, y: .84);
        s.prop('daily_plate', x - .34, z - .34, y: .84);
        s.prop('daily_teapot', x - .3, z + .29, y: .84);
        s.prop('daily_wine_bottle', x + .34, z - .34, y: .84);
        s.prop('daily_gaiwan', x + .34, z, y: .84);
      }
      for (final z in [-7.0, -2.2, 2.2, 7.0]) {
        s.put('lantern', side * 5.66, z, side < 0 ? 'west' : 'east');
      }
      s.prop('nature_sunflower', side * 7.43, 7.2);
      s.prop('nature_oak', side * 12, 10.5);
    }
    s.prop('period_altar', 0, -8.74);
    s.prop('daily_bouquet', 0, -8.74, y: .97);
    s.prop('daily_gift', -.73, -8.74, y: .97);
  },
};
