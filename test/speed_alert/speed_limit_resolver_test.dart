import 'package:bussejiwa/core/models/bus.dart';
import 'package:bussejiwa/features/speed_alert/local_zone_repository.dart';
import 'package:bussejiwa/features/speed_alert/speed_limit_resolver.dart';
import 'package:bussejiwa/features/speed_alert/speed_zone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final mondayMorningPeak = DateTime(2026, 12, 7, 7, 30);
  final mondayNightOffPeak = DateTime(2026, 12, 7, 22, 30);

  group('SpeedLimitResolver - Bus Classifications', () {
    final resolver = SpeedLimitResolver(
      policy: LimitPolicy.advanced,
      zoneRepository: LocalZoneRepository(initialZones: const []),
    );

    test('applies SLD 90 km/h cap on motorway for Express/Excursion/Charter and 80 for Stage', () {
      final road = RoadData(
        name: 'PLUS North-South Expy',
        highway: 'motorway',
        maxspeedKmh: 110,
        isOneway: true,
        fetchedAt: mondayMorningPeak,
        queryLat: 3.0,
        queryLng: 101.7,
      );

      for (final type in [BusType.express, BusType.excursion, BusType.charter]) {
        final resolved = resolver.resolve(
          busType: type,
          lat: 3.0,
          lng: 101.7,
          roadData: road,
          now: mondayMorningPeak,
        );
        expect(resolved.effectiveLimitKmh, 90);
        expect(resolved.busClassCapKmh, 90);
      }

      final stageResolved = resolver.resolve(
        busType: BusType.stage,
        lat: 3.0,
        lng: 101.7,
        roadData: road,
        now: mondayMorningPeak,
      );
      expect(stageResolved.effectiveLimitKmh, 80);
    });

    test('differentiates trunk, primary, secondary, residential, and living_street caps', () {
      expect(resolver.busClassCapFor(BusType.express, 'trunk', isOneway: true), 90);
      expect(resolver.busClassCapFor(BusType.express, 'trunk', isOneway: false), 80);
      expect(resolver.busClassCapFor(BusType.excursion, 'trunk', isOneway: true), 80);
      expect(resolver.busClassCapFor(BusType.charter, 'primary'), 80);
      expect(resolver.busClassCapFor(BusType.stage, 'primary'), 60);
      expect(resolver.busClassCapFor(BusType.express, 'secondary_link'), 70);
      expect(resolver.busClassCapFor(BusType.stage, 'residential'), 40);
      expect(resolver.busClassCapFor(BusType.express, 'living_street'), 30);
    });
  });

  group('SpeedLimitResolver - OSM Tag Parsing', () {
    test('parses numeric, mph, symbolic, and conditional speed strings', () {
      expect(SpeedLimitResolver.parseOsmSpeed('90'), 90);
      expect(SpeedLimitResolver.parseOsmSpeed('50 mph'), 80);
      expect(SpeedLimitResolver.parseOsmSpeed('MY:motorway'), 110);
      expect(SpeedLimitResolver.parseOsmSpeed('MY:urban'), 50);
      expect(SpeedLimitResolver.parseOsmSpeed('none'), isNull);

      const conditional = '30 @ (Mo-Fr 06:30-08:00,12:30-14:30)';
      expect(
        SpeedLimitResolver.parseConditionalSpeed(conditional, mondayMorningPeak),
        30,
      );
      expect(
        SpeedLimitResolver.parseConditionalSpeed(conditional, mondayNightOffPeak),
        isNull,
      );
    });

    test('prioritizes maxspeed:bus over posted maxspeed', () {
      final resolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
      );
      final road = RoadData(
        name: 'Jalan Tun Razak',
        highway: 'primary',
        maxspeedKmh: 80,
        busMaxspeedKmh: 60,
        fetchedAt: mondayMorningPeak,
        queryLat: 3.16,
        queryLng: 101.72,
      );
      final resolved = resolver.resolve(
        busType: BusType.express,
        lat: 3.16,
        lng: 101.72,
        roadData: road,
        now: mondayMorningPeak,
      );
      expect(resolved.effectiveLimitKmh, 60);
      expect(resolved.source, LimitSource.explicitBusTag);
    });
  });

  group('SpeedLimitResolver - Mitigating OSM Gaps', () {
    test('infers urban cap when maxspeed is missing using landuse/crossings/GTFS stops', () {
      final resolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
      );
      final road = RoadData(
        name: 'Jalan Chow Kit',
        highway: 'primary',
        inUrbanLanduse: true,
        nearbyCrossingCount: 3,
        fetchedAt: mondayMorningPeak,
        queryLat: 3.16,
        queryLng: 101.69,
      );
      final resolved = resolver.resolve(
        busType: BusType.express,
        lat: 3.16,
        lng: 101.69,
        roadData: road,
        now: mondayMorningPeak,
      );
      expect(resolved.effectiveLimitKmh, 60);
      expect(resolved.source, LimitSource.urbanHeuristic);

      // Even without roadData, dense GTFS bus stops trigger urban cap.
      final stopUrban = resolver.resolve(
        busType: BusType.express,
        lat: 3.16,
        lng: 101.69,
        nearbyBusStopCount: 4,
        now: mondayMorningPeak,
      );
      expect(stopUrban.effectiveLimitKmh, 50);
      expect(stopUrban.source, LimitSource.urbanHeuristic);
    });

    test('detects urban corridor from GTFS stop density helper', () {
      final stops = [
        (lat: 3.1400, lng: 101.6900),
        (lat: 3.1410, lng: 101.6910),
        (lat: 3.1420, lng: 101.6915),
      ];
      expect(
        LocalZoneRepository.isUrbanByStopDensity(3.1410, 101.6910, stops),
        isTrue,
      );
      expect(
        LocalZoneRepository.isUrbanByStopDensity(3.2500, 101.8000, stops),
        isFalse,
      );
    });

    test('enforces school peak 30 km/h and off-peak 50 km/h from local & OSM POIs', () {
      final resolver = SpeedLimitResolver(policy: LimitPolicy.advanced);
      final peak = resolver.resolve(
        busType: BusType.express,
        lat: 5.4024,
        lng: 100.3046,
        now: mondayMorningPeak,
      );
      expect(peak.effectiveLimitKmh, 30);
      expect(peak.source, LimitSource.sensitiveZone);
      expect(peak.isHighRiskZone, isTrue);

      final offPeak = resolver.resolve(
        busType: BusType.express,
        lat: 5.4024,
        lng: 100.3046,
        now: mondayNightOffPeak,
      );
      expect(offPeak.effectiveLimitKmh, 50);
    });


    test('enforces always-on 40 km/h hospital zone and always-on school caution mode', () {
      final resolver = SpeedLimitResolver(policy: LimitPolicy.advanced);
      final res = resolver.resolve(
        busType: BusType.express,
        lat: 3.1715,
        lng: 101.7010,
        now: mondayNightOffPeak,
      );
      expect(res.effectiveLimitKmh, 40);
      expect(res.source, LimitSource.sensitiveZone);
      expect(res.activeZoneLabel, contains('Hospital'));
      expect(res.reason, contains('40 km/h'));

      final cautionResolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
        alwaysOnSchoolCaution: true,
      );
      final schoolRoad = RoadData(
        name: 'Jalan Sekolah',
        highway: 'primary',
        maxspeedKmh: 70,
        nearbyPois: const [
          OsmPoi(
            id: 's1',
            name: 'SK Taman Tun',
            amenity: 'school',
            lat: 3.15,
            lng: 101.63,
          ),
        ],
        fetchedAt: mondayNightOffPeak,
        queryLat: 3.15,
        queryLng: 101.63,
      );
      final cautionRes = cautionResolver.resolve(
        busType: BusType.express,
        lat: 3.15,
        lng: 101.63,
        roadData: schoolRoad,
        now: mondayNightOffPeak,
      );
      expect(cautionRes.effectiveLimitKmh, 35);
      expect(cautionRes.reason, contains('School Zone'));
    });

    test('supports source:maxspeed and nearbyUrbanWaysCount step-down on trunk/primary', () {
      final resolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
      );
      final urbanTrunk = RoadData(
        name: 'Jalan Kuching',
        highway: 'trunk',
        nearbyUrbanWaysCount: 3,
        fetchedAt: mondayMorningPeak,
        queryLat: 3.17,
        queryLng: 101.68,
      );
      final res = resolver.resolve(
        busType: BusType.express,
        lat: 3.17,
        lng: 101.68,
        roadData: urbanTrunk,
        now: mondayMorningPeak,
      );
      expect(res.effectiveLimitKmh, 60);
      expect(res.source, LimitSource.urbanHeuristic);
      expect(res.reason, 'Urban Heuristic Fallback (60 km/h)');

      final sourceUrbanRoad = RoadData(
        name: 'Jalan Ampang',
        highway: 'primary',
        sourceMaxspeed: 'MY:urban',
        fetchedAt: mondayMorningPeak,
        queryLat: 3.16,
        queryLng: 101.73,
      );
      final resSource = resolver.resolve(
        busType: BusType.express,
        lat: 3.16,
        lng: 101.73,
        roadData: sourceUrbanRoad,
        now: mondayMorningPeak,
      );
      expect(resSource.effectiveLimitKmh, 50);
    });

    test('retains context via hysteresis up to 60s/500m then drops to conservative fallback (60/50)', () {
      final resolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
      );
      final recentRoad = RoadData(
        name: 'PLUS Highway',
        highway: 'motorway',
        maxspeedKmh: 110,
        fetchedAt: mondayMorningPeak.subtract(const Duration(seconds: 45)),
        queryLat: 3.0,
        queryLng: 101.7,
      );
      final retained = resolver.resolve(
        busType: BusType.express,
        lat: 3.0,
        lng: 101.7,
        roadData: recentRoad,
        now: mondayMorningPeak,
      );
      expect(retained.retainedByHysteresis, isTrue);
      expect(retained.isStale, isFalse);
      expect(retained.effectiveLimitKmh, 90);
      expect(retained.busClassRule, 'Express Bus • Cap 90 km/h');

      final staleRoad = RoadData(
        name: 'PLUS Highway',
        highway: 'motorway',
        maxspeedKmh: 110,
        fetchedAt: mondayMorningPeak.subtract(const Duration(minutes: 2)),
        queryLat: 3.0,
        queryLng: 101.7,
      );
      final expressStale = resolver.resolve(
        busType: BusType.express,
        lat: 3.0,
        lng: 101.7,
        roadData: staleRoad,
        now: mondayMorningPeak,
      );
      expect(expressStale.isStale, isTrue);
      expect(expressStale.effectiveLimitKmh, 60); // Conservative safe fallback
      expect(expressStale.roadName, 'Unknown Road');
      expect(expressStale.reason, 'Conservative Safe Fallback (60 km/h)');

      final stageStale = resolver.resolve(
        busType: BusType.stage,
        lat: 3.0,
        lng: 101.7,
        roadData: staleRoad,
        now: mondayMorningPeak,
      );
      expect(stageStale.effectiveLimitKmh, 50);
    });

    test('applies sharp curve and traffic calming safety penalties', () {
      final resolver = SpeedLimitResolver(
        policy: LimitPolicy.advanced,
        zoneRepository: LocalZoneRepository(initialZones: const []),
      );
      final curvyRoad = RoadData(
        name: 'Gerik Federal Route 4',
        highway: 'primary',
        hasSharpCurve: true,
        fetchedAt: mondayMorningPeak,
        queryLat: 5.5,
        queryLng: 101.3,
      );
      final res = resolver.resolve(
        busType: BusType.express,
        lat: 5.5,
        lng: 101.3,
        roadData: curvyRoad,
        now: mondayMorningPeak,
      );
      expect(res.effectiveLimitKmh, 70);
      expect(res.isHighRiskZone, isTrue);
    });
  });

  group('SpeedLimitResolver simple table (default, agreed by the team)', () {
    final resolver = SpeedLimitResolver(
      zoneRepository: LocalZoneRepository(initialZones: const []),
    );
    RoadData road(String highway, {double? maxspeed, bool curve = false}) => RoadData(
          name: 'Test Road',
          highway: highway,
          maxspeedKmh: maxspeed,
          hasSharpCurve: curve,
          inUrbanLanduse: true,
          nearbyCrossingCount: 5,
          fetchedAt: mondayMorningPeak,
          queryLat: 5.35,
          queryLng: 100.3,
        );
    double limitOn(RoadData r, {BusType type = BusType.stage}) => resolver
        .resolve(busType: type, lat: 5.35, lng: 100.3, roadData: r, now: mondayMorningPeak)
        .effectiveLimitKmh;

    test('is the default policy', () {
      expect(SpeedLimitResolver().policy, LimitPolicy.simpleTable);
    });

    test('one limit per road type, same for every bus type', () {
      for (final type in BusType.values) {
        expect(limitOn(road('motorway'), type: type), 90);
        expect(limitOn(road('trunk'), type: type), 80);
        expect(limitOn(road('primary'), type: type), 80);
        expect(limitOn(road('secondary'), type: type), 80);
        expect(limitOn(road('tertiary'), type: type), 60);
        expect(limitOn(road('unclassified'), type: type), 60);
        expect(limitOn(road('primary_link'), type: type), 80);
        expect(limitOn(road('residential'), type: type), 50);
        expect(limitOn(road('living_street'), type: type), 30);
        expect(limitOn(road('service'), type: type), 30);
      }
    });

    test('lower road sign wins, higher sign never goes above the table / 90', () {
      expect(limitOn(road('primary', maxspeed: 70)), 70);
      expect(limitOn(road('motorway', maxspeed: 110)), 90);
      expect(limitOn(road('trunk', maxspeed: 90)), 80);
    });

    test('no urban guess and no curve reduction (urban tags + curve ignored)', () {
      expect(limitOn(road('primary', curve: true)), 80);
    });

    test('no road found uses 60', () {
      final res = resolver.resolve(
        busType: BusType.express,
        lat: 5.35,
        lng: 100.3,
        now: mondayMorningPeak,
      );
      expect(res.effectiveLimitKmh, 60);
    });

    test('school / hospital zones are not used', () {
      final res = SpeedLimitResolver().resolve(
        busType: BusType.express,
        lat: 5.4024,
        lng: 100.3046,
        roadData: road('primary'),
        now: mondayMorningPeak,
      );
      expect(res.source, isNot(LimitSource.sensitiveZone));
    });

    test('road class is passed on for the rating', () {
      final res = resolver.resolve(
        busType: BusType.stage,
        lat: 5.35,
        lng: 100.3,
        roadData: road('trunk_link'),
        now: mondayMorningPeak,
      );
      expect(res.roadClass, 'trunk');
    });
  });
}
