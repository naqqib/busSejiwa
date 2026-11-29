// makes fake gps traces into test_data/traces/ (csv + geojson)
// run: dart run tool/generate_traces.dart
import 'dart:convert';
import 'dart:io';

import 'package:bussejiwa/features/test_data/east_west_highway.dart';
import 'package:bussejiwa/features/test_data/gps_sample.dart';
import 'package:bussejiwa/features/test_data/gps_trace_simulator.dart';

void main() {
  final out = Directory('test_data/traces')..createSync(recursive: true);
  final start = DateTime.utc(2026, 11, 1, 0); // 08:00 Malaysia time

  for (final profile in DriverProfile.all) {
    for (final route in [eastWestHighwayGerikToJeli, eastWestHighwayJeliToGerik]) {
      final dir = route == eastWestHighwayGerikToJeli ? 'gerik_jeli' : 'jeli_gerik';
      final trace = GpsTraceSimulator(
        route: route,
        profile: profile,
        start: start,
        seed: 42,
      ).generate();

      final base = '${out.path}/ewh_${dir}_${profile.name}';
      File('$base.csv').writeAsStringSync(
        [GpsSample.csvHeader, ...trace.map((s) => s.toCsvRow())].join('\n'),
      );
      File('$base.geojson').writeAsStringSync(
        const JsonEncoder.withIndent(' ').convert(_geoJson(trace, route.name)),
      );

      final over = trace.where((s) => s.trueSpeedKmh > s.limitKmh + 3).length;
      stdout.writeln(
        '${base.split('/').last}: ${trace.length} samples, '
        '${trace.last.distanceKm.toStringAsFixed(1)} km, '
        '${(trace.length / 60).toStringAsFixed(0)} min, '
        '$over s above limit',
      );
    }
  }
}

Map<String, Object> _geoJson(List<GpsSample> trace, String name) => {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {'name': name},
          'geometry': {
            'type': 'LineString',
            // Every 10th point keeps the file small.
            'coordinates': [
              for (var i = 0; i < trace.length; i += 10) [trace[i].lng, trace[i].lat],
            ],
          },
        },
      ],
    };