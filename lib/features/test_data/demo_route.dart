import 'east_west_highway.dart';

export 'east_west_highway.dart';

/// Demo Kuala Lumpur urban-to-terminal route (~9.5 km) with realistic speed
/// limits and a high-risk school/interchange zone for live HUD simulation.
final SimRoute klSentralToTbsRoute = SimRoute(
  'KL Sentral → TBS Kuala Lumpur',
  const [
    RouteWaypoint(
      'KL Sentral',
      3.1342,
      101.6865,
      limitKmh: 50,
      roadName: 'Jalan Stesen Sentral',
    ),
    RouteWaypoint(
      'Jalan Travers',
      3.1304,
      101.6808,
      limitKmh: 50,
      roadName: 'Jalan Travers',
    ),
    RouteWaypoint(
      'Jalan Syed Putra',
      3.1235,
      101.6788,
      limitKmh: 60,
      roadName: 'Jalan Syed Putra',
    ),
    RouteWaypoint(
      'Mid Valley School Zone',
      3.1168,
      101.6774,
      limitKmh: 40,
      highRisk: true,
      roadName: 'Jalan Syed Putra (School Zone)',
    ),
    RouteWaypoint(
      'Jalan Klang Lama',
      3.1055,
      101.6812,
      limitKmh: 60,
      roadName: 'Jalan Klang Lama',
    ),
    RouteWaypoint(
      'Salak Expy West',
      3.0972,
      101.6935,
      limitKmh: 80,
      roadName: 'Salak Expressway (E37)',
    ),
    RouteWaypoint(
      'Salak Expy East',
      3.0895,
      101.7052,
      limitKmh: 80,
      roadName: 'Salak Expressway (E37)',
    ),
    RouteWaypoint(
      'Bandar Tasik Selatan',
      3.0812,
      101.7104,
      limitKmh: 50,
      highRisk: true,
      roadName: 'MRR2 / BTS Approach',
    ),
    RouteWaypoint(
      'TBS Kuala Lumpur',
      3.0772,
      101.7114,
      limitKmh: 40,
      roadName: 'Terminal Bersepadu Selatan',
    ),
  ],
);

/// Demo Penang corridor (~11 km) passing the SMK Penang Free school zone and
/// USM Sungai Dua zone defined in `defaultMalaysianZones`.
final SimRoute penangSentralToSgNibongRoute = SimRoute(
  'Komtar → Sungai Nibong',
  const [
    RouteWaypoint(
      'Komtar Terminal',
      5.4145,
      100.3297,
      limitKmh: 50,
      roadName: 'Jalan Penang',
    ),
    RouteWaypoint(
      'Jalan Dato Keramat',
      5.4106,
      100.3168,
      limitKmh: 60,
      roadName: 'Jalan Dato Keramat',
    ),
    RouteWaypoint(
      'SMK Penang Free',
      5.4024,
      100.3046,
      limitKmh: 35,
      highRisk: true,
      roadName: 'Jalan Masjid Negeri (School Zone)',
    ),
    RouteWaypoint(
      'Gelugor',
      5.3820,
      100.3112,
      limitKmh: 70,
      roadName: 'Jalan Sultan Azlan Shah',
    ),
    RouteWaypoint(
      'USM / Sungai Dua',
      5.3559,
      100.3025,
      limitKmh: 40,
      highRisk: true,
      roadName: 'Jalan Sungai Dua (School Zone)',
    ),
    RouteWaypoint(
      'Sungai Nibong',
      5.3342,
      100.3016,
      limitKmh: 50,
      roadName: 'Sungai Nibong Bus Terminal',
    ),
  ],
);

/// All built-in demo routes available in the Live Speed simulator.
final List<SimRoute> demoRoutes = [
  klSentralToTbsRoute,
  eastWestHighwayGerikToJeli,
  eastWestHighwayJeliToGerik,
  penangSentralToSgNibongRoute,
];

/// Selects the best matching demo route for a bus's `route` label.
SimRoute defaultDemoRouteForRouteName(String? routeName) {
  final lower = (routeName ?? '').toLowerCase();
  if (lower.contains('penang') || lower.contains('nibong')) {
    return penangSentralToSgNibongRoute;
  }
  if (lower.contains('jeli') && lower.indexOf('jeli') < lower.indexOf('gerik')) {
    return eastWestHighwayJeliToGerik;
  }
  if (lower.contains('gerik') || lower.contains('jeli')) {
    return eastWestHighwayGerikToJeli;
  }
  return klSentralToTbsRoute;
}
