// 职责: 搭建职场、医疗、悬疑及追逐场景，按米制道具尺寸预留走位和取景空间。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/services/director/navigation.dart
part of 'locations.dart';

final Map<String, void Function(_Location)> _dramaSets = {
  'open_office': (s) {
    s.room(13, 14, wall: '#DADFCF', floor: '#747D85');
    for (final side in _Location.sides) {
      s.prop('interiors_sash', 3 * side, -6.65);
      s.prop('urban_planter', 3 * side, -5.95);
      s.prop('office_partition', 4.8 * side, 1.8, yaw: 90, color: '#246963');
      for (final z in [-3.2, .0, 3.2]) {
        final x = side * 2.65;
        s.prop('table', x, z, yaw: 90, color: '#EDCE99');
        s.prop('monitor', x, z, y: .75, yaw: side * 90, color: '#303F49');
        s.prop('furnishings_task_chair', x + side * 1, z, yaw: -side * 90);
        s.prop(
          'office_partition',
          x - side * .74,
          z,
          yaw: 90,
          color: '#35746C',
        );
        s.prop(z == 0 ? 'daily_bubble_tea' : 'documents', x, z + .5, y: .75);
      }
    }
    s.prop('whiteboard', 0, -5.2, color: '#DDF1F7');
    s.prop('filing_cabinet', 5.7, 4, color: '#597173');
    s.prop('furnishings_printer', 5.7, 4, y: 1.2, scale: .7);
    s.prop('daily_backpack', -3.2, 1.14);
  },
  'auditorium': (s) {
    s.room(14, 19, wall: '#594048', floor: '#7B353C', height: 6);
    s.prop('interiors_stage', 0, -6.6);
    s.box(0, -8.64, 5.8, 2.8, .12, '#DCE4E5', y: 1.35);
    s.prop('venues_lectern', -1.75, -5.4, y: .6);
    s.prop('venues_microphone', 1.25, -5.3, y: .6);
    for (final side in _Location.sides) {
      s.prop('stairs', side * 2.5, -3.88, color: '#B78D65');
      s.prop('furnishings_speaker', side * 4.8, -4.7, scale: 1.45);
      for (var row = 0; row < 5; row++) {
        for (var i = 0; i < 4; i++) {
          s.prop(
            'furnishings_folding_chair',
            side * (1.55 + i * .9),
            row * 1.45 - 1,
            yaw: 180,
          );
        }
      }
      s.prop('venues_spotlight', side * 5.9, .1, yaw: -side * 135);
    }
    s.prop('venues_studio_camera', -2.2, 7, yaw: 170);
  },
  'interrogation': (s) {
    s.room(6.6, 8, wall: '#53686F', floor: '#546063');
    s.box(0, -3.94, 3.9, 1.6, .12, '#283136', y: .92);
    s.box(0, -3.83, 3.6, 1.33, .1, '#547483', y: 1.05);
    s.prop('furnishings_wall_clock', 2.45, -3.955, y: 2.05);
    s.prop('daily_camcorder', -2.58, -3.5, yaw: 47, y: 2.45);
    s.box(-2.58, -3.675, .5, .1, .65, '#2B3A46', y: 2.35);
    s.prop('table', 0, -1.65, color: '#9EAEB3');
    for (final side in _Location.sides) {
      s.prop('chair', side * 1.33, -1.65, yaw: -side * 90, color: '#353D44');
    }
    s.prop('furnishings_pendant', 0, -1.65, y: 2.8);
    s.prop('documents', -.42, -1.65, y: .75, yaw: 70);
    s.prop('daily_water_bottle', .56, -1.58, y: .75);
    s.prop('daily_tablet', -.1, -1.65, y: .75);
    s.prop('door_leaf', -3.25, 1.4, yaw: 90, color: '#273F49');
  },
  'courtroom': (s) {
    s.room(14, 17, wall: '#D4BB91', floor: '#94694F', height: 5);
    s.box(0, -6.425, 5.4, .3, 3.4, '#77503E');
    s.box(0, -4.38, 3, .15, .66, '#AB7852');
    s.prop('venues_judge_bench', 0, -5.65, y: .3);
    s.prop('venues_scales', 0, -7.98, y: 2.4, scale: 2);
    s.box(0, -8, 1.65, .14, 1, '#653F2C', y: 2.26);
    s.prop('venues_witness_stand', -3.75, -4.3, yaw: 35);
    s.prop('venues_jury_box', 5.2, -3, yaw: -90);
    for (final side in _Location.sides) {
      s.prop('interiors_wainscot', side * 4.3, -8.38);
      s.prop('furnishings_wingback', side * .86, -6.92, y: .3);
      s.prop('table', side * 3, -.5, color: '#683E2A');
      s.prop('venues_law_books', side * 3.45, -.5, y: .75);
      s.prop('chair', side * 3, .45, yaw: 180, color: '#874E2F');
      for (final x in [2.42, 4.53]) {
        s.prop('venues_court_rail', side * x, 2);
        for (final z in [3.4, 5.1, 6.8]) {
          s.prop('bench', x * side, z, yaw: 180, color: '#714C35', scale: 1.27);
        }
      }
    }
  },
  'ward': (s) {
    s.room(8, 9, wall: '#DEECEA', floor: '#A6C0BD');
    s.box(-1.7, -4.42, 3.6, 2.9, .16, '#A7DAE0');
    s.prop('interiors_bay', -1.7, -3.87);
    s.box(2.73, -4.43, 2.34, 1.01, .14, '#478C8B', y: 1.46);
    s.box(2.73, -4.31, .66, .18, .1, '#E8F9F0', y: 1.87);
    s.box(2.73, -4.31, .18, .66, .1, '#E8F9F0', y: 1.63);
    s.prop('furnishings_wall_clock', .84, -4.455, y: 2.21, scale: 1.28);
    s.prop('interiors_radiator', -3.91, -1.59, yaw: 90);
    s.prop('furnishings_coat_tree', -3.55, -.12);
    s.prop('venues_lockers', 3.6, -1.15, yaw: -90);
    s.prop('hospital_bed', -1.5, -1.98, color: '#F0F3EA');
    s.prop('iv_stand', -.5, -2.66, color: '#6E899F');
    s.prop('furnishings_nightstand', -2.6, -2.8);
    s.prop('daily_gift', -2.6, -2.8, y: .54);
    s.prop('venues_medical_cart', .76, -3.65);
    s.prop('venues_vital_monitor', .76, -3.65, y: .971);
    s.prop('venues_privacy_curtain', 1.22, -1.99, yaw: -57);
    s.prop('venues_medical_cart', 1.97, .17, yaw: -25);
    s.prop('daily_fruit_bowl', 2.12, .24, y: .971);
    s.prop('daily_flask', 1.75, .06, y: .971);
    s.prop('daily_teddy', -1.63, -2.72, y: .65, yaw: 13);
    s.prop('daily_bouquet', -1.04, -3.75, y: .51);
    s.prop('furnishings_folding_chair', -2.8, -.97, yaw: 116);
    s.prop('wheelchair', -2.75, 1.7, yaw: 145, color: '#42748C');
    s.prop('interiors_sink', 2.75, -3.84);
    s.prop('venues_walker', 2.69, -2.4);
    s.prop('sofa', 3.25, 1.8, yaw: -90, color: '#508D83');
    s.prop('daily_duffel', 3.02, .32);
  },
  'hospital_corridor': (s) {
    s.room(6, 23, wall: '#ECF4F1', floor: '#BACCCF');
    s.prop('interiors_sliding', 0, -11.2);
    s.box(0, -10.95, 1.1, .32, .14, '#BC4149', y: 2.57);
    s.prop('furnishings_wall_clock', -2.4, -11.455, y: 2.26);
    for (final side in _Location.sides) {
      for (final z in [-7.0, .0, 7.0]) {
        s.prop('door_leaf', side * 2.95, z, yaw: 90, color: '#4A8E92');
        s.box(side * 2.89, z, .22, .28, .56, '#224963', y: 2.29);
        s.box(side * 2.935, z + 3.5, .13, .14, 5.6, '#63A99F', y: .92);
      }
      s.prop('venues_waiting_seats', side * 2.29, 3, yaw: -side * 90);
      s.prop('venues_waiting_seats', side * 2.29, -3.4, yaw: -side * 90);
    }
    s.prop('venues_medical_cart', -2, -8.61, yaw: 30);
    s.prop('wheelchair', 2, -5.45, yaw: -66, color: '#38618C');
    s.prop('venues_linen_cart', 2.19, 8.75, yaw: -90);
  },
  'police_office': (s) {
    s.room(11, 10, wall: '#BDC6C7', floor: '#626D79');
    s.prop('interiors_slats', -3.5, -4.75);
    // 同一条线索在桌上的档案和白板的三个证物区之间呼应。
    s.prop('whiteboard', -.35, -3.78, scale: 1.7, color: '#E9EBDE');
    for (final (x, y) in [(-1.0, 1.52), (-.34, 2.05), (.32, 1.41)]) {
      s.box(x, -3.65, .42, .53, .1, '#B4A284', y: y);
      s.box(x, -3.59, .33, .28, .1, '#3C5057', y: y + .16);
      s.prop('sphere', x, -3.50, y: y + .45, scale: .11, color: '#A83327');
    }
    s.prop('furnishings_bookcase', 1.88, -4.65, scale: 1.21);
    s.prop('furnishings_bookcase', 3.33, -4.65, scale: 1.21);
    s.prop('furnishings_wall_clock', 2.6, -4.94, y: 2.67, scale: 1.42);
    s.prop('filing_cabinet', -4.63, -3.73, color: '#39505D');
    s.prop('furnishings_printer', -4.63, -3.73, y: 1.2, scale: .71);
    s.prop('venues_lockers', -5.1, -.55, yaw: 90);
    s.prop('furnishings_coat_tree', -4.56, -2.5);
    s.prop('furnishings_fan', 1.48, -3.57, yaw: -22);
    s.prop('daily_satchel', -2.27, .31, yaw: 37);
    for (final z in [-2.7, -1.7, -.7, .3]) {
      s.prop(
        'filing_cabinet',
        4.93,
        z,
        yaw: -90,
        scale: 1.15,
        color: '#475965',
      );
    }
    for (final side in _Location.sides) {
      final x = side * 2.85;
      s.prop('table', x, -.5, color: '#B48F6D');
      s.prop('furnishings_task_chair', x, -1.47);
      s.prop('monitor', x + .39, -.4, y: .75, yaw: 180, color: '#374653');
      s.prop('documents', x - .23, -.61, y: .75, yaw: 15);
      s.prop('daily_landline', x - .58, -.42, y: .75);
      s.prop('furnishings_task_light', x + .49, -.81, y: .75, yaw: 180);
      s.prop('daily_flask', x + .64, -.18, y: .75);
      s.prop('chair', x, .42, yaw: 180, color: '#3B546E');
    }
    s.prop('venues_lockers', -4.88, 2.6, yaw: 90);
    s.prop('daily_briefcase', 2.2, .31);
    s.prop('furnishings_coat_tree', 4.7, 3.74);
  },
  'executive_office': (s) {
    s.room(12, 13, wall: '#554945', floor: '#AA8C74', height: 4.3);
    for (final side in _Location.sides) {
      s.prop('interiors_sash', 3.55 * side, -6.16);
      s.prop('furnishings_bookcase', .62 * side, -6.1, scale: 1.05);
    }
    s.prop('furnishings_executive_desk', .35, -3.4, yaw: 180);
    s.prop('furnishings_wingback', .35, -4.42);
    s.prop('daily_laptop', .86, -3.4, y: .765, yaw: 180);
    s.prop('daily_envelope', .18, -3.19, y: .765, scale: 1.3, yaw: -18);
    s.prop('furnishings_task_light', -.28, -3.5, y: .765);
    s.prop('furnishings_sectional', -4.34, 1.3, yaw: 90);
    s.prop('furnishings_nesting_tables', -2.6, 1.34, yaw: 90);
    s.prop('floor_lamp', -4.45, -.7, color: '#E9B76F');
    s.prop('interiors_slats', 3.52, -.42);
    s.prop('furnishings_glass_case', 4.71, .26);
    s.prop('furnishings_console', 3.03, .1);
    s.prop('venues_globe', 3.03, .1, y: .85);
    s.prop('daily_briefcase', -1.52, -3.54);
  },
  'meeting_room': (s) {
    s.room(11, 12, wall: '#E2DBCE', floor: '#7F8A8E');
    s.box(0, -5.8, 4.4, 2.3, .4, '#1D3647', y: .87);
    s.box(0, -5.55, 4.1, 2, .1, '#53839B', y: 1.02);
    s.prop('conference_table', 0, -3.6, color: '#825841', scale: 1.35);
    s.prop('venues_projector', 0, -3.6, y: 1.0125, yaw: 180);
    for (final side in _Location.sides) {
      s.prop('interiors_sash', side * 5.15, 0, yaw: -side * 90);
      s.prop('furnishings_task_chair', side, -4.98);
      for (final z in [-1.2, 1.83]) {
        s.prop('conference_table', side * 2.53, z, yaw: 90, color: '#825841');
        for (final offset in [-.92, .0, .92]) {
          s.prop(
            'furnishings_task_chair',
            side * 3.62,
            z + offset,
            yaw: -side * 90,
          );
          s.prop('daily_water_bottle', side * 2.36, z + offset, y: .75);
        }
      }
    }
    s.prop('daily_laptop', -2.62, -1.2, y: .75, yaw: -90);
    s.prop('documents', 2.67, 1.73, y: .75);
  },
  'operating_room': (s) {
    s.room(10, 11, wall: '#7FA9AB', floor: '#668789');
    // 无影灯、头端监护仪和侧边器械台把抢救区围成三面，前方留给演员。
    s.prop('venues_exam_couch', 0, -1.5, yaw: 72, scale: 1.27);
    s.box(.29, -1.59, 1.56, .1, .91, '#127F7B', y: .905, yaw: 18);
    s.box(.43, -1.16, 1.56, .42, .1, '#127F7B', y: .49, yaw: 18);
    s.prop('venues_medical_cart', -1.9, -1.87, yaw: 16, scale: 1.15);
    s.prop(
      'venues_vital_monitor',
      -1.9,
      -1.87,
      y: 1.11665,
      scale: 1.66,
      yaw: 16,
    );
    s.prop('iv_stand', 1.47, -2.78, color: '#E1EBEF', scale: 1.13);
    s.prop('venues_ultrasound', 2.14, -1.25, yaw: -51, scale: 1.12);
    s.prop('interiors_sink', 3.64, -4.95);
    s.prop('interiors_sliding', 0, -5.2);
    s.prop('venues_lockers', -3.43, -4.81);
    s.prop('venues_privacy_curtain', -3.63, -1.11, yaw: 25);
    s.prop('venues_linen_cart', -3.51, 1.82);
    s.prop('venues_medical_cart', 2.63, .92, yaw: -43);
    s.prop('daily_tablet', 2.63, .92, y: .971, yaw: -43);
    s.prop('furnishings_glass_case', 4.63, -2.46, yaw: -90);
    s.prop('furnishings_glass_case', 4.63, -1.58, yaw: -90);
    s.box(0, -4.99, 1.29, .36, .1, '#C74239', y: 2.54);
    for (final side in _Location.sides) {
      final x = side * .65;
      final z = -1.5 - side * .21;
      s.box(x, z, .13, 1.1, .13, '#A9C6CA', y: 2.5);
      s.prop('cylinder', x, z, y: 2.27, color: '#DEEDEE');
      s.props.last['scale'] = [.97, .23, .97];
      s.prop('torus', x, z, y: 2.14, scale: .94, color: '#427A80');
      for (var i = 0; i < 6; i++) {
        final angle = math.pi * i / 3;
        s.prop(
          'sphere',
          x + .29 * math.cos(angle),
          z + .29 * math.sin(angle),
          y: 2.16,
          scale: .18,
          color: '#FFF4CB',
        );
      }
    }
  },
  'garage': (s) {
    s.room(22, 26, wall: '#727E87', floor: '#49535A', height: 4);
    for (final side in _Location.sides) {
      for (final z in [-9.0, -3.0, 3.0, 9.0]) {
        final x = side * 3.6;
        s.box(x, z, .78, 4, .78, '#A7B2BC');
        s.box(x, z, .82, .61, .82, '#ECA934', y: .68);
        s.box(x, z, .82, .2, .82, '#292E37', y: .42);
        s.box(side * 7, z, 5.8, .1, .1, '#EAE7D5', y: -.075);
      }
      s.prop('urban_charger', side * 10, -6, yaw: -90 * side);
      s.prop('transit_sedan', side * 6.73, -6, yaw: -90 * side);
      s.prop('urban_traffic_cone', side * 2, -10);
    }
    // 卷闸与横停的皮卡封住远端出口，车头两侧留给演员绕行。
    s.box(0, -12.75, 6.12, 3.42, .38, '#262B34');
    for (var i = 0; i < 9; i++) {
      s.box(0, -12.51, 5.91, .19, .1, '#414B52', y: .22 + i * .35);
    }
    s.box(0, -8.98, 6.45, .54, .53, '#434A50', y: 3.46);
    s.box(0, -8.67, 3.76, .52, .12, '#E39B35', y: 3.18);
    for (var i = 0; i < 7; i++) {
      s.box(.05, 3.6 - i * 2.2, .13, .1, 1.16, '#E1D5B8', y: -.076);
    }
    for (final side in _Location.sides) {
      s.box(2.74 * side, 0, .13, .1, 22, '#E4BE66', y: -.078);
      s.box(
        side * .42,
        -2.57,
        .15,
        .1,
        1.24,
        '#E1D5B8',
        y: -.073,
        yaw: side * 44,
      );
      s.prop('urban_traffic_cone', side * 2.95, -3.77);
      s.prop('urban_bollard', side * 2.85, -8.92);
    }
    s.prop('transit_pickup', .64, -6.39, yaw: 108);
    s.prop('daily_duffel', -2.15, -2.06, scale: 1.42, yaw: 26);
    s.prop('transit_expedition', -6.54, 0, yaw: 90);
    s.prop('transit_roadster', 6.89, 6, yaw: -90);
    s.prop('transit_motorbike', 6.3, .9, yaw: -114);
    s.prop('urban_power_box', -6, 10.77);
    s.prop('road_barrier', -1.5, -11.4, yaw: 20, color: '#B54939');
    s.prop('urban_no_entry', 1.46, -11.73);
  },
  'ransacked_flat': (s) {
    s.room(8, 9, wall: '#A49A7C', floor: '#7B5E4B');
    s.prop('interiors_sash', -1.5, -4.19);
    s.prop('single_bed', -2.8, -2.62, color: '#ABACA3');
    s.prop('wardrobe', 2.66, -3.89, color: '#584338');
    s.prop('furnishings_garment_rail', 3.32, -1.91, yaw: -90);
    s.prop('chair', 1.72, -2.59, yaw: 58, color: '#C4B48B');
    s.prop('storage_chest', -.56, -3.04, yaw: -26, color: '#8F7250');
    s.prop('suitcase', -1.65, -2.19, yaw: 42, color: '#6E382F');
    s.prop('daily_passport', -1.08, -1.92, y: .008, yaw: -37, scale: 1.3);
    for (var i = 0; i < 7; i++) {
      s.prop(
        'documents',
        -1.9 + i * .58,
        -1.4 + (i % 3) * .22,
        y: .008,
        yaw: i * 74.0,
        color: '#F6EED4',
      );
    }
    s.prop('furnishings_cheval_mirror', -3.34, .33, yaw: 60);
    s.prop('furnishings_shoe_cabinet', 3.31, 2.37, yaw: -90);
    s.prop('daily_backpack', 2.61, 1.45, yaw: -43);
    s.prop('daily_wallet', 1.92, .54);
    s.prop('book', -2.16, .87, yaw: 23, color: '#8D3E32');
    s.prop('daily_alarm', -1.48, .95, yaw: 31);
  },
  'stairwell': (s) {
    // 两段折返梯共用后方半层平台，中央挑空保留仰拍视线。
    s.room(8, 10, wall: '#C5BDA8', floor: '#8B8A7C', height: 7.4);
    s.prop('interiors_flight', -2.6, -.35);
    s.prop('interiors_flight', 2.6, -.35, yaw: 180, y: 2.91);
    s.box(0, -3.82, 7.8, .23, 2.14, '#A6A293', y: 2.68);
    s.box(2.6, 3.02, 2, .23, 1.94, '#A6A293', y: 5.59);
    s.prop('railing', 0, -2.86, scale: 1.5, y: 2.91, color: '#375251');
    s.prop('interiors_sash', 0, -4.82, y: 2.91);
    s.prop('door_leaf', -.35, -4.95, color: '#4B6857');
    s.prop('furnishings_sconce', .56, -4.88, y: 1.88);
    s.prop('urban_power_box', -2.4, -4.24, scale: .7);
    s.prop('transit_bicycle', 2.94, -1.44, yaw: -17);
    s.prop('daily_paper_bag', 2.24, .78);
    s.prop('urban_postbox', -3, 3.47, scale: .65);
  },
  'newsroom': (s) {
    s.room(14, 13, wall: '#1B324D', floor: '#2F4257', height: 4.8);
    s.box(0, -6.035, 9, 3.84, .93, '#174772');
    for (var i = -2; i <= 2; i++) {
      s.box(
        i * 1.7,
        -5.5,
        1.63,
        2.5,
        .14,
        i.isEven ? '#187C9C' : '#275D87',
        y: .93,
      );
    }
    s.box(0, -5.515, 8.7, .29, .11, '#C5483C', y: .51);
    s.prop('venues_news_desk', -.35, -2.72);
    s.prop('daily_tablet', .03, -2.66, y: .909);
    s.prop('furnishings_task_chair', -.5, -3.76);
    s.prop('venues_teleprompter', -1.66, .86, yaw: 160);
    s.prop('venues_studio_camera', -2.17, 2.12, yaw: 160);
    s.prop('venues_studio_camera', 3.59, -.3, yaw: -120);
    for (final side in _Location.sides) {
      s.prop('venues_softbox', side * 4.42, 2.97, yaw: -side * 137);
      s.prop('furnishings_speaker', side * 5.54, -3.77);
    }
    s.prop('table', 3.92, 5.26, color: '#182736');
    s.prop('venues_mixing_desk', 3.68, 5.26, y: .75);
    s.prop('daily_headphones', 4.47, 5.26, y: .75);
  },
  'gym': (s) {
    s.room(16, 16, wall: '#C8C6BB', floor: '#3A414A', height: 5.2);
    s.box(0, 0, 7.6, .1, 7.6, '#A96C43', y: -.077);
    for (final side in _Location.sides) {
      s.box(side * 3.5, 0, .13, .1, 7.1, '#F3D09B', y: -.07);
      s.box(0, side * 3.49, 6.83, .1, .13, '#F3D09B', y: -.07);
      s.prop('venues_lockers', side * 4.3, -7.34, scale: 1.2);
      s.prop('furnishings_reading_bench', side * 4.3, -5.76);
    }
    s.prop('venues_basketball_hoop', 0, -6.19);
    s.prop('daily_duffel', 4.3, -5.76, y: .47);
    for (final z in [-3.0, .0, 3.0]) {
      s.prop('venues_treadmill', -6.11, z, yaw: -90);
      s.prop('venues_exercise_bike', 6.11, z, yaw: 90);
    }
    s.prop('venues_plyo_box', -4.86, 5.19);
    s.prop('venues_stability_ball', 5.3, 4.84);
    s.prop('venues_rowing_machine', 5.32, 6.53, yaw: 90);
  },
  'control_room': (s) {
    s.room(15, 13, wall: '#1C2C39', floor: '#273848', height: 5);
    for (var i = -2; i <= 2; i++) {
      for (var row = 0; row < 2; row++) {
        final alert = i == 0 && row == 1;
        s.box(
          i * 2.4,
          -6.245,
          2.28,
          1.34,
          .51,
          alert ? '#A03933' : '#215175',
          y: 1.33 + 1.46 * row,
        );
        s.box(
          i * 2.4,
          -5.94,
          1.73,
          .12,
          .1,
          alert ? '#FFD38D' : '#50BDBB',
          y: 1.59 + 1.46 * row,
        );
      }
    }
    for (final side in _Location.sides) {
      for (final z in [-2.74, 1.13]) {
        final x = side * 3.3;
        s.prop('conference_table', x, z, color: '#637789');
        for (final dx in [-.7, .7]) {
          s.prop(
            'monitor',
            x + dx,
            z - .23,
            y: .75,
            scale: 1.44,
            color: '#151E29',
          );
          s.prop('furnishings_task_chair', x + dx, z + 1.13, yaw: 180);
          s.prop('daily_tablet', x + dx, z + .28, y: .75);
        }
      }
      s.prop('venues_lockers', side * 6.53, -1.4, yaw: -side * 90);
    }
    s.prop('venues_lectern', 2.02, 4.75, yaw: 180);
  },
  'bank': (s) {
    s.room(13, 13, wall: '#CABB97', floor: '#8F9991', height: 5.5);
    s.prop('interiors_arch', 4.44, -2.85);
    s.prop('interiors_wainscot', -3.57, -6.24);
    s.prop('interiors_sash', .55, -6.18);
    s.prop('furnishings_wall_clock', -1.4, -2.935, y: 3.39, scale: 1.8);
    s.box(-1.4, -3.1, 8.15, .81, .18, '#774934', y: 3.38);
    for (final x in [-4.1, -1.4, 1.3]) {
      s.box(x, -3.15, 2.68, 1.09, .82, '#804C32');
      s.box(x, -3.15, 2.68, .13, .28, '#553E34', y: 3.25);
      for (var i = -5; i <= 5; i++) {
        final pass = i.abs() <= 1;
        s.box(
          x + i * .25,
          -3.15,
          .1,
          pass ? 1.63 : 2.16,
          .1,
          '#AB8D55',
          y: pass ? 1.62 : 1.09,
        );
      }
      s.prop('furnishings_bar_stool', x, -4.04);
    }
    s.prop('daily_briefcase', -1.4, -2.91, y: 1.09);
    s.prop('daily_landline', 1.29, -3.38, y: 1.09);
    for (final side in _Location.sides) {
      s.prop('column', 4.68 * side, 1.33, scale: 1.8, color: '#E4D0A2');
      s.prop(
        'bench',
        3.36 * side,
        3.59,
        yaw: 180,
        scale: 1.48,
        color: '#72452D',
      );
    }
    s.prop('suitcase', -2.14, 2.82, color: '#43372C');
  },
  'press': (s) {
    s.room(12, 11, wall: '#AA9B7A', floor: '#836244', height: 4.1);
    s.box(1.88, -5.43, 3.7, 2.8, .14, '#E9DDB4');
    s.prop('interiors_sash', 1.88, -5.17);
    s.prop('furnishings_bookcase', -4.86, -5.03, scale: 1.35);
    s.prop('furnishings_bookcase', 4.86, -5.03, scale: 1.35);
    s.prop('furnishings_console', -2.44, -4.31);
    s.prop('furnishings_radiogram', -2.44, -4.31, y: .85);
    s.prop('furnishings_task_light', -.37, -2.91, y: .765);
    s.prop('furnishings_pendant', .25, -2.87, y: 3.3, scale: 1.26);
    s.prop('chair', -1.97, -.12, yaw: -90, color: '#703F21');
    s.prop('interiors_radiator', 5.92, 1, yaw: -90);
    // 铅字抽屉和横向分格的样稿板。
    s.box(3.34, -3.21, 2.52, 1.04, .78, '#643F2D');
    s.box(3.34, -3.21, 2.64, .11, .88, '#A47C51', y: 1.04);
    for (var row = 0; row < 4; row++) {
      for (var i = 0; i < 3; i++) {
        s.box(
          2.52 + i * .82,
          -2.79,
          .77,
          .19,
          .1,
          '#906442',
          y: .08 + row * .24,
        );
        s.box(
          2.52 + i * .82,
          -2.71,
          .18,
          .1,
          .1,
          '#D9BD86',
          y: .12 + row * .24,
        );
      }
    }
    s.prop('documents', 2.77, -3.21, y: 1.15, scale: 1.74, yaw: 22);
    s.prop('daily_camera', 3.85, -3.21, y: 1.15, scale: 1.68, yaw: -12);
    s.box(5.89, -2.1, .22, 1.68, 3.2, '#623F30', y: 1.23);
    for (var i = 0; i < 4; i++) {
      s.box(5.76, -3.23 + i * .74, .1, 1.08, .61, '#D8CAB1', y: 1.52);
    }
    s.prop('interiors_slats', -2.5, -5.19);
    s.prop('furnishings_wall_clock', -.46, -5.455, y: 2.25);
    for (final z in [-2.2, -.35, 1.5]) {
      s.prop('open_shelf', -5.32, z, yaw: 90, scale: 1.26, color: '#583C2F');
      for (final h in [.05, .485, .925, 1.365]) {
        s.prop('book', -5.32, z + .2, y: h * 1.26, color: '#CCA469');
        s.prop('documents', -5.32, z - .21, y: h * 1.26, yaw: 90);
      }
    }
    s.prop('table', -2.87, -.21, yaw: 90, color: '#5E432E');
    s.prop('documents', -2.87, 0, y: .75, yaw: 13);
    s.prop('furnishings_task_light', -2.8, -.72, y: .75);
    s.prop('furnishings_console', 3.53, .74, yaw: -90);
    s.prop('daily_landline', 3.53, .74, y: .85, yaw: -90);
    s.prop('furnishings_fan', 4.39, 2.2, yaw: -132);
    s.prop('furnishings_executive_desk', .3, -2.96, yaw: 180);
    s.prop('chair', .36, -3.93, color: '#663F28');
    s.prop('daily_fedora', .85, -2.88, y: .765);
    s.prop('book', .16, -2.94, y: .765, color: '#70473A');
  },
  'lift': (s) {
    s.room(9, 8, wall: '#555961', floor: '#B6A99D');
    s.prop('interiors_elevator', 0, -2.38, scale: 1.32);
    s.box(0, -1.01, 2.95, .22, .25, '#333B41', y: 3.4);
    for (final side in _Location.sides) {
      s.box(2.94 * side, -1.03, 2.95, 3.6, .24, '#8F775E');
      s.box(1.9 * side, -.86, .22, .51, .1, '#292A30', y: 1.02);
      s.prop('furnishings_sconce', 3.4 * side, -.79, y: 1.95);
    }
    s.prop('venues_luggage_cart', 2.87, 1.28, yaw: -18);
    s.prop('daily_ring_case', -1.33, .35, yaw: 31, scale: 1.5);
    s.prop('furnishings_console', -3.82, 1.53, yaw: 90);
    s.prop('daily_bouquet', -3.82, 1.53, y: .85);
  },
  'subway': (s) {
    // 列车沿站台左侧停靠，右侧扶梯前后均留出绕行距离。
    s.room(16, 32, wall: '#748491', floor: '#9EAAA9', height: 5.5);
    s.box(-6.13, 0, 2.84, 3.47, 29, '#D5E0E3');
    s.box(-4.65, 0, .12, .32, 29, '#136B69', y: .43);
    for (final z in [-12.0, -6.0, .0, 6.0, 12.0]) {
      s.box(-4.63, z, .14, 2.44, 1.68, '#4F5D64');
      for (final side in _Location.sides) {
        s.box(-4.51, z + side * .42, .1, 1, .68, '#163544', y: 1.2);
        s.box(-4.645, z + side * 1.93, .13, 1.16, 1.73, '#224052', y: 1.1);
      }
    }
    s.box(-3.62, 0, .22, .1, 31, '#EABD42', y: -.073);
    for (final z in [-10.0, -4.0, 4.0, 10.0]) {
      s.box(2.34, z, .71, 5.5, .71, '#DBE3DB');
      s.box(2.34, z, .75, .44, .75, '#146E6B', y: 1.33);
    }
    // 换乘导向板、线路图和候车椅形成三层侧景，列车与扶梯间留通行带。
    s.box(.48, -4.03, 3.01, .74, .24, '#1D3440', y: 2.75);
    s.prop('furnishings_wall_clock', 1.47, -3.845, y: 2.84, scale: 1.29);
    for (final side in _Location.sides) {
      s.box(
        .01,
        -3.85,
        .24,
        .24,
        .1,
        side < 0 ? '#E1A42E' : '#56BCA6',
        y: 3.02 + side * .16,
      );
      s.box(.48, -3.85, .54, .1, .1, '#E1EBDD', y: 3.08 + side * .16);
    }
    s.box(-.55, -15.82, 6.3, 2.86, .34, '#E5E4CB', y: 1.16);
    s.box(-.55, -15.57, 5.65, .2, .17, '#16836E', y: 2.56);
    for (var i = 0; i < 7; i++) {
      s.box(
        -3.14 + i * .86,
        -15.45,
        .29,
        .36,
        .12,
        i == 3 ? '#E3A039' : '#274956',
        y: 2.48,
      );
    }
    s.prop('venues_waiting_seats', .13, -12.7, scale: 1.18);
    s.prop('urban_recycle', 3.46, -12.53);
    s.prop('venues_waiting_seats', 2.61, -1.04, yaw: -90, scale: 1.22);
    s.prop('suitcase', 1.85, -1.9, yaw: -28, scale: 1.14, color: '#D25941');
    s.prop('daily_paper_bag', 2.11, .16);
    for (var i = 0; i < 5; i++) {
      s.box(-2.8, i * 6.0 - 12, .97, .1, .22, '#E9C85C', y: -.074);
    }
    s.prop('interiors_escalator', 5.5, -4.3);
    s.prop('urban_wayfinder', 4.58, 1.23, yaw: -60);
    s.prop('venues_waiting_seats', 2.74, 7, yaw: -90);
    s.prop('suitcase', 1.95, 6.05, color: '#D38436');
    s.prop('venues_waiting_seats', 2.74, -7, yaw: -90);
  },
  'dock_ambush': (s) {
    // 视线沿装卸通道直抵船舷，东西两侧箱垛之间留出横穿路线。
    s.hour = 16;
    s.line('water', -55, -24, 55, -24, 'north', width: 34, color: '#2D83A2');
    s.line('paving', -5, -7, -5, 30, 'center', width: 48, color: '#868781');
    s.prop('transit_ferry', 1.8, -14.5, yaw: -76, y: -.23);
    s.prop('transit_sailboat', -8.9, -19.8, yaw: 54, y: -.18);
    s.prop('transit_rowboat', -2.72, -8.55, yaw: 82, y: -.1);
    s.prop('buildings_warehouse', -25, 8, yaw: 90);
    s.prop('buildings_factory', 25.5, 9, yaw: -90);
    for (final x in [-11.0, -4.8, -1.48, 1.48, 4.8, 11.0]) {
      s.prop('urban_bollard', x, -6.61);
    }
    for (var i = 0; i < 12; i++) {
      s.box(
        -8.25 + i * 1.5,
        -5.97,
        1.49,
        .1,
        .33,
        i.isEven ? '#E4AC36' : '#333D41',
        y: -.073,
      );
    }
    for (final (x, z, paint, base) in [
      (-4.9, -2.6, '#A54E39', .0),
      (5.1, -1.9, '#22647E', .0),
      (-7.5, 6.1, '#326058', .0),
      (4.5, 8.6, '#B56038', .0),
      (-4.9, -2.6, '#326058', 2.61),
    ]) {
      s.box(x, z, 2.48, 2.61, 6.12, paint, y: base);
      for (final side in _Location.sides) {
        s.box(
          x + side * .59,
          z + 3.13,
          1.13,
          2.41,
          .12,
          '#45535A',
          y: base + .1,
        );
        s.box(x + side * .38, z + 3.24, .11, 2.24, .1, '#B7BCB1', y: base + .2);
      }
      for (var i = 0; i < 6; i++) {
        s.box(
          x - x.sign * 1.25,
          z - 2.5 + i * 1.0,
          .1,
          2.45,
          .12,
          paint,
          y: base + .08,
        );
      }
    }
    s.prop('transit_box_truck', -10.04, -.82, yaw: 13);
    s.prop('transit_pickup', 9.3, 5.15, yaw: 68);
    s.prop('storage_chest', 2.54, -2.77, scale: 1.62, color: '#9A683D');
    s.prop('storage_chest', 2.48, -2.77, y: .8343, color: '#B88D4C');
    s.prop('daily_duffel', 2.45, -1.82, yaw: -28, scale: 1.45);
    s.prop('urban_traffic_cone', -2.77, -.72);
    s.prop('urban_traffic_cone', -2.12, -1.75);
    s.prop('urban_avenue_lamp', 8.4, -4.5, yaw: -90);
    s.prop('urban_avenue_lamp', -7.5, -4.5, yaw: 90);
  },
};
