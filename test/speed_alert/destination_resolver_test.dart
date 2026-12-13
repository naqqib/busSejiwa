import 'dart:convert';

import 'package:bussejiwa/features/speed_alert/destination_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('DestinationResolver.extractDestinationName', () {
    test('extracts destination from route arrows, colons, and loop suffixes', () {
      expect(
        DestinationResolver.extractDestinationName('KL Sentral → TBS Kuala Lumpur'),
        'TBS Kuala Lumpur',
      );
      expect(
        DestinationResolver.extractDestinationName('101: Weld Quay ↔ Teluk Bahang'),
        'Teluk Bahang',
      );
      expect(
        DestinationResolver.extractDestinationName('Komtar Loop'),
        'Komtar',
      );
      expect(
        DestinationResolver.extractDestinationName('Ipoh - Amanjaya'),
        'Amanjaya',
      );
      expect(
        DestinationResolver.extractDestinationName(
          'Penang Sentral → TBS Kuala Lumpur (PLUS Highway)',
        ),
        'TBS Kuala Lumpur',
      );
      expect(
        DestinationResolver.extractDestinationName(
          'Jertih → Tanjung Malim (East-West Highway)',
        ),
        'Tanjung Malim',
      );
      expect(
        DestinationResolver.extractDestinationName(
          'TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)',
        ),
        'Larkin Sentral',
      );
      expect(
        DestinationResolver.extractOriginName(
          'Jertih → Tanjung Malim (East-West Highway)',
        ),
        'Jertih',
      );
      expect(
        DestinationResolver.extractOriginName('Komtar Loop'),
        isNull,
      );
      expect(
        DestinationResolver.extractDestinationName('Route 101'),
        isNull,
      );
      expect(
        DestinationResolver.extractDestinationName('   '),
        isNull,
      );
      expect(
        DestinationResolver.extractDestinationName(null),
        isNull,
      );
    });
  });

  group('DestinationResolver.resolveOriginForRoute & offline hubs', () {
    test('resolves Tanjung Malim and Jertih hubs offline', () async {
      var httpCalls = 0;
      final resolver = DestinationResolver(
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('[]', 200);
        }),
      );

      final dest = await resolver.resolveForRoute(
        'Jertih → Tanjung Malim (East-West Highway)',
      );
      final origin = await resolver.resolveOriginForRoute(
        'Jertih → Tanjung Malim (East-West Highway)',
      );

      expect(dest, isNotNull);
      expect(dest!.label, 'Tanjung Malim');
      expect(dest.lat, closeTo(3.6836, 0.001));
      expect(origin, isNotNull);
      expect(origin!.label, 'Jertih');
      expect(origin.lat, closeTo(5.7366, 0.001));
      expect(httpCalls, 0);
    });
  });

  group('DestinationResolver.resolveForRoute', () {
    test('resolves built-in Malaysian terminals offline without calling HTTP', () async {
      var httpCalls = 0;
      final resolver = DestinationResolver(
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('[]', 200);
        }),
      );

      final tbs = await resolver.resolveForRoute('KL Sentral → TBS Kuala Lumpur');
      expect(tbs, isNotNull);
      expect(tbs!.label, 'TBS Kuala Lumpur');
      expect(tbs.lat, closeTo(3.0772, 0.001));
      expect(tbs.lng, closeTo(101.7114, 0.001));

      final sgNibong = await resolver.resolveForRoute('Komtar → Sungai Nibong');
      expect(sgNibong, isNotNull);
      expect(sgNibong!.label, 'Sungai Nibong');
      expect(sgNibong.lat, closeTo(5.3342, 0.001));
      expect(sgNibong.lng, closeTo(100.3016, 0.001));
      expect(httpCalls, 0);
    });

    test('parses Nominatim response and caches lookups in memory', () async {
      var httpCalls = 0;
      final resolver = DestinationResolver(
        client: MockClient((request) async {
          httpCalls++;
          expect(request.url.host, 'nominatim.openstreetmap.org');
          expect(request.url.queryParameters['q'], 'Teluk Bahang');
          return http.Response(
            json.encode([
              {'lat': '5.4581', 'lon': '100.2134'},
            ]),
            200,
          );
        }),
      );

      final first = await resolver.resolveForRoute('101: Weld Quay ↔ Teluk Bahang');
      expect(first, isNotNull);
      expect(first!.label, 'Teluk Bahang');
      expect(first.lat, closeTo(5.4581, 0.0001));
      expect(first.lng, closeTo(100.2134, 0.0001));

      // Second lookup for the same destination hits in-memory cache.
      final second = await resolver.resolveForRoute('Weld Quay → Teluk Bahang');
      expect(second, isNotNull);
      expect(second!.lat, first.lat);
      expect(httpCalls, 1);
    });

    test('returns null cleanly when Nominatim fails or returns empty list', () async {
      final resolver = DestinationResolver(
        client: MockClient((_) async => http.Response('[]', 503)),
      );

      final pin = await resolver.resolveForRoute('Town → Unknown Destination Hub');
      expect(pin, isNull);
    });
  });
}
