// 职责: 用城市交通、年代厂区和架空山门组织多段室外调度。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/models/director/stock.dart
part of 'locations.dart';

final Map<String, void Function(_Location)> _outdoorSets = {
  'last_bus': (s) {
    s.hour = 18;
    s.weather = 'rain';
    s.floor(42, 7, '#858994');
    s.line('road', -36, -7.5, 36, -7.5, 'north', width: 8);
    s.line('water', -42, -21, 42, -21, 'north', width: 15);
    s.prop('urban_bus_stop', -3.6, 1.55, yaw: 145);
    s.prop('daily_duffel', -1.45, .9, yaw: 21);
    s.put('lantern', 3.85, -2.6, 'east', scale: .92);
    s.prop('urban_street_clock', 2.3, -2.4, yaw: -28);
    s.prop('urban_phone_kiosk', 5, 1.9, yaw: -110);
    s.prop('transit_city_bus', -1.8, -5.5, yaw: 90);
    s.prop('transit_sedan', 12, -9.4, yaw: -90);
    s.prop('transit_ferry', 6, -21, yaw: -87);
    for (var i = -4; i <= 4; i++) {
      s.prop('urban_guardrail', i * 4.0, -12.5);
      if (i.isOdd) {
        s.prop('urban_avenue_lamp', i * 4.0, -11.9);
        s.prop('nature_willow', i * 4.0, -32);
      }
    }
    for (final side in _Location.sides) {
      s.prop('buildings_highrise', side * 10, -47);
      s.prop('urban_planter', side * 7, .4);
      s.prop('urban_park_bench', side * 10, 2, yaw: 180);
    }
  },
  'factory_gate': (s) {
    s.hour = 16.5;
    s.floor(48, 26, '#BCAC91');
    s.line('road', 0, -14, 0, 24, 'center', width: 7);
    s.prop('buildings_factory', -3, -23);
    s.prop('buildings_warehouse', 24, -17, yaw: -90);
    s.prop('transit_box_truck', 7.4, -8, yaw: -36);
    s.prop('urban_postbox', -4.3, -1);
    s.prop('daily_canvas_tote', -3.5, .1);
    s.prop('urban_park_bench', 6, -.9);
    s.prop('daily_envelope', 6.4, -.9, y: .46, yaw: 18);
    s.box(-8, 2, 6, .18, 4, '#475C5A', y: 2.7);
    for (final side in _Location.sides) {
      final group = side < 0 ? 'west' : 'east';
      s.line('wall', side * 3.8, -3, side * 23, -3, group, color: '#9F6654');
      s.box(side * 3.65, -3, .7, 3.3, .7, '#6A5148');
      s.prop('urban_utility_pole', side * 12, 5);
      s.prop('nature_birch', side * 13, -6);
      s.line('route', side * 2.5, -8, side * 2.5, 12, 'crowd');
      for (final x in [-10.8, -5.2]) {
        s.box(x, 2 + side * 1.8, .14, 2.7, .14, '#454848');
      }
    }
    for (var i = 0; i < 5; i++) {
      s.prop('transit_bicycle', -10 + i * 1.0, 2, yaw: 10);
    }
  },
  'sky_altar': (s) {
    s.hour = 17.5;
    s.floor(17, 24, '#6E828E');
    s.prop('fantasy_portal', 0, -10, scale: 1.45);
    for (final side in _Location.sides) {
      final group = side < 0 ? 'west' : 'east';
      s.line('water', side * 13, -23, side * 13, 20, group, width: 9);
      for (var i = 0; i < 4; i++) {
        s.prop(
          'fantasy_column',
          side * 6.5,
          i * 5.0 - 8,
          yaw: -side * 30,
          scale: i == 2 && side < 0 ? .45 : 1.2,
        );
      }
      s.prop('fantasy_spirit_tree', side * 11, -13);
      s.prop('nature_peak', side * 13, -36, scale: 1.5);
      for (var i = 0; i < 3; i++) {
        final x = side * (19 + i * 7.0), z = 7 - i * 13.0;
        final h = 4 + i * 2.0 + (side > 0 ? 2 : 0);
        s.prop('fantasy_sky_island', x, z, y: h);
        s.prop('nature_pine', x, z, y: h + 3.944, scale: .6);
      }
    }
  },
};
