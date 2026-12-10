// Generates lib/features/dashboard/live_monitoring/demo_route.dart:
// the East-West Highway (FT4) Gerik -> Jeli demo route, following the REAL
// FT4 road.
//
// Version 1 used a general routing server and sometimes snapped Naqqib's rough
// points onto forest tracks. This version downloads only the FT4 road itself
// from OpenStreetMap (Overpass API), finds the path along it from Gerik to
// Jeli, and then gives each part of that road the speed limit / high-risk flag
// / road name of the nearest of Naqqib's 12 points.
//
// Run once from the project root (needs Node 18+ and internet):
//     node tool/gen_demo_route.mjs
//
// Nothing in lib/features/test_data/ is changed.

import { mkdirSync, writeFileSync } from 'node:fs';

// Copied from lib/features/test_data/east_west_highway.dart
const W = [
  ['Gerik town', 5.4283, 101.1289, 60, false, 'FT4 Gerik town'],
  ['Gerik east', 5.4395, 101.1520, 80, false, 'FT4 East-West Highway'],
  ['Kampung Lawin', 5.4650, 101.2000, 80, false, 'FT4 East-West Highway'],
  ['Banding approach', 5.5050, 101.2700, 60, true, 'FT4 sharp curves near Tasik Banding'],
  ['Tasik Banding curves', 5.5300, 101.3150, 60, true, 'FT4 downhill curve to Pulau Banding'],
  ['Pulau Banding', 5.5480, 101.3440, 80, false, 'FT4 Banding bridge'],
  ['Temengor lake', 5.5650, 101.3900, 70, false, 'FT4 Temengor'],
  ['Belum hills', 5.5950, 101.4600, 50, true, 'FT4 hilly stretch, Belum'],
  ['Titiwangsa range', 5.6350, 101.5500, 60, true, 'FT4 winding descent, Titiwangsa'],
  ['Kampung Kalai', 5.6600, 101.6400, 80, false, 'FT4 East-West Highway'],
  ['Jeli approach', 5.6850, 101.7500, 60, false, 'FT4 Jeli town'],
  ['Jeli town', 5.7010, 101.8430, 60, false, 'FT4 Jeli town'],
].map(([name, lat, lng, limitKmh, highRisk, roadName]) =>
  ({ name, lat, lng, limitKmh, highRisk, roadName }));

const MIN_SPACING_KM = 0.075; // keep a point about every 75 m

const OVERPASS_URLS = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
];
// Main roads (trunk / primary) with ref 4 or FT4, in a box around Gerik-Jeli.
const QUERY = `[out:json][timeout:90];
way["highway"~"^(trunk|primary)$"]["ref"~"^(FT)?4($|;)"](5.30,101.00,5.85,102.00);
out geom;`;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function haversineKm(a, b) {
  const rad = (d) => (d * Math.PI) / 180;
  const dLat = rad(b.lat - a.lat);
  const dLng = rad(b.lng - a.lng);
  const x =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(x));
}

async function downloadFt4Ways() {
  for (let attempt = 1; attempt <= 3; attempt++) {
    for (const url of OVERPASS_URLS) {
      try {
        console.log(`Downloading FT4 from ${url} (try ${attempt})...`);
        const res = await fetch(url, {
          method: 'POST',
          headers: {
            'User-Agent': 'BusSejiwa-CAT304-student-project',
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ data: QUERY }).toString(),
        });
        if (res.ok) {
          const j = await res.json();
          const ways = (j.elements ?? []).filter((e) => e.type === 'way' && e.geometry);
          if (ways.length) return ways;
        }
      } catch (_) {
        /* try the next server */
      }
    }
    await sleep(3000 * attempt);
  }
  throw new Error('Could not download FT4 from Overpass. Try again in a few minutes.');
}

// ---- graph of FT4 points -------------------------------------------------
function buildGraph(ways) {
  const pos = new Map(); // key -> {lat,lng}
  const adj = new Map(); // key -> [[key, km], ...]
  const keyOf = (p) => `${p.lat.toFixed(6)},${p.lon.toFixed(6)}`;
  for (const w of ways) {
    for (let i = 0; i < w.geometry.length; i++) {
      const p = w.geometry[i];
      const k = keyOf(p);
      if (!pos.has(k)) {
        pos.set(k, { lat: p.lat, lng: p.lon });
        adj.set(k, []);
      }
      if (i > 0) {
        const q = w.geometry[i - 1];
        const kq = keyOf(q);
        const d = haversineKm(pos.get(kq), pos.get(k));
        adj.get(kq).push([k, d]);
        adj.get(k).push([kq, d]);
      }
    }
  }
  return { pos, adj };
}

function nearestNode(pos, target) {
  let best = null;
  let bestD = Infinity;
  for (const [k, p] of pos) {
    const d = haversineKm(p, target);
    if (d < bestD) {
      bestD = d;
      best = k;
    }
  }
  return { key: best, km: bestD };
}

function shortestPath(adj, from, to) {
  const dist = new Map([[from, 0]]);
  const prev = new Map();
  const done = new Set();
  const open = new Set([from]);
  while (open.size) {
    let u = null;
    let ud = Infinity;
    for (const k of open) {
      const d = dist.get(k);
      if (d < ud) {
        ud = d;
        u = k;
      }
    }
    if (u === to) break;
    open.delete(u);
    done.add(u);
    for (const [v, w] of adj.get(u)) {
      if (done.has(v)) continue;
      const nd = ud + w;
      if (nd < (dist.get(v) ?? Infinity)) {
        dist.set(v, nd);
        prev.set(v, u);
        open.add(v);
      }
    }
  }
  if (!dist.has(to)) return null;
  const path = [];
  for (let k = to; k !== undefined; k = prev.get(k)) path.push(k);
  return path.reverse();
}

function thin(points) {
  const out = [points[0]];
  for (let i = 1; i < points.length - 1; i++) {
    if (haversineKm(out[out.length - 1], points[i]) >= MIN_SPACING_KM) out.push(points[i]);
  }
  out.push(points[points.length - 1]);
  return out;
}

const esc = (s) => s.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$');

// ---- main ----------------------------------------------------------------
const ways = await downloadFt4Ways();
console.log(`Got ${ways.length} FT4 road pieces.`);
const { pos, adj } = buildGraph(ways);

const start = nearestNode(pos, W[0]);
const end = nearestNode(pos, W[W.length - 1]);
console.log(
  `Start is ${start.km.toFixed(1)} km from "${W[0].name}", ` +
    `end is ${end.km.toFixed(1)} km from "${W[W.length - 1].name}".`);

const keyPath = shortestPath(adj, start.key, end.key);
if (!keyPath) {
  throw new Error(
    'FT4 pieces are not connected between Gerik and Jeli (a gap in the OSM data). ' +
      'Tell Claude and share this message.');
}
const path = thin(keyPath.map((k) => pos.get(k)));

let lengthKm = 0;
for (let i = 1; i < path.length; i++) lengthKm += haversineKm(path[i - 1], path[i]);
console.log(`Road path: ${path.length} points, about ${lengthKm.toFixed(0)} km.`);

// Match each of Naqqib's points to the nearest point on the road, in order.
const idx = [0];
for (let i = 1; i < W.length - 1; i++) {
  let best = idx[i - 1];
  let bestD = Infinity;
  for (let j = idx[i - 1]; j < path.length; j++) {
    const d = haversineKm(path[j], W[i]);
    if (d < bestD) {
      bestD = d;
      best = j;
    }
  }
  idx.push(best);
  if (bestD > 6) {
    console.log(`WARNING: "${W[i].name}" is ${bestD.toFixed(1)} km from the road path.`);
  }
}
idx.push(path.length - 1);

const dense = path.map((p, j) => {
  let leg = 0;
  for (let i = 0; i < W.length - 1; i++) if (idx[i] <= j) leg = i;
  return { ...p, leg: W[leg] };
});

const lines = dense.map(({ lat, lng, leg }) =>
  `    RouteWaypoint('${esc(leg.name)}', ${lat.toFixed(6)}, ${lng.toFixed(6)}, ` +
  `limitKmh: ${leg.limitKmh}, highRisk: ${leg.highRisk}, roadName: '${esc(leg.roadName)}'),`);

const dart = `// GENERATED by tool/gen_demo_route.mjs - do not edit by hand.
// East-West Highway (FT4) Gerik -> Jeli following the real road (OpenStreetMap).
import '../../test_data/east_west_highway.dart';

final SimRoute demoRoadRoute = SimRoute(
  'East-West Highway (FT4) Gerik → Jeli (road-following)',
  const [
${lines.join('\n')}
  ],
);
`;

const out = 'lib/features/dashboard/live_monitoring/demo_route.dart';
mkdirSync('lib/features/dashboard/live_monitoring', { recursive: true });
writeFileSync(out, dart);
console.log(`Wrote ${dense.length} points to ${out}`);
