import fs from "fs";
import AdmZip from "adm-zip";
import { initializeApp, cert } from "firebase-admin/app";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import GtfsRealtimeBindings from "gtfs-realtime-bindings";

const serviceAccount = JSON.parse(
  fs.readFileSync(new URL("./serviceAccountKey.json", import.meta.url), "utf8")
);

initializeApp({ credential: cert(serviceAccount) });
const db = getFirestore();

const STATIC_URL =
  "https://api.data.gov.my/gtfs-static/prasarana?category=rapid-bus-penang";
const REALTIME_URL =
  "https://api.data.gov.my/gtfs-realtime/vehicle-position/prasarana?category=rapid-bus-penang";

// Parse a single CSV line safely (handles quoted commas)
function parseCsvLine(line) {
  const result = [];
  let current = "";
  let inQuotes = false;
  for (const ch of line) {
    if (ch === '"') inQuotes = !inQuotes;
    else if (ch === "," && !inQuotes) {
      result.push(current.trim());
      current = "";
    } else current += ch;
  }
  result.push(current.trim());
  return result;
}

// 1. Fetch GTFS Static ZIP and build routeId -> "302: Weld Quay - Batu Maung"
async function loadRouteMap() {
  console.log("Fetching Rapid Penang GTFS Static routes & stop names...");
  const res = await fetch(STATIC_URL);
  if (!res.ok) throw new Error(`GTFS Static HTTP ${res.status}`);

  const zip = new AdmZip(Buffer.from(await res.arrayBuffer()));

  // 1. Load stop_id -> stop_name from stops.txt
  const stopNameById = new Map();
  const stopsEntry = zip.getEntry("stops.txt");
  if (stopsEntry) {
    const lines = stopsEntry.getData().toString("utf8").split(/\r?\n/).filter(Boolean);
    const h = parseCsvLine(lines[0]);
    const idIdx = h.indexOf("stop_id");
    const nameIdx = h.indexOf("stop_name");
    for (const line of lines.slice(1)) {
      const cols = parseCsvLine(line);
      if (cols[idIdx] && cols[nameIdx]) {
        stopNameById.set(cols[idIdx], cols[nameIdx]);
      }
    }
  }

  // 2. Pick one sample trip_id per route_id from trips.txt
  const sampleTripToRoute = new Map();
  const seenRoutes = new Set();
  const tripsEntry = zip.getEntry("trips.txt");
  if (tripsEntry) {
    const lines = tripsEntry.getData().toString("utf8").split(/\r?\n/).filter(Boolean);
    const h = parseCsvLine(lines[0]);
    const rIdx = h.indexOf("route_id");
    const tIdx = h.indexOf("trip_id");
    for (const line of lines.slice(1)) {
      const cols = parseCsvLine(line);
      const rId = cols[rIdx];
      const tId = cols[tIdx];
      if (rId && tId && !seenRoutes.has(rId)) {
        seenRoutes.add(rId);
        sampleTripToRoute.set(tId, rId);
      }
    }
  }

  // 3. Find first & last stop for each sample trip from stop_times.txt
  const routeEndpoints = new Map(); // route_id -> { firstSeq, firstStop, lastSeq, lastStop }
  const stEntry = zip.getEntry("stop_times.txt");
  if (stEntry) {
    const lines = stEntry.getData().toString("utf8").split(/\r?\n/).filter(Boolean);
    const h = parseCsvLine(lines[0]);
    const tIdx = h.indexOf("trip_id");
    const sIdx = h.indexOf("stop_id");
    const seqIdx = h.indexOf("stop_sequence");

    for (const line of lines.slice(1)) {
      const cols = parseCsvLine(line);
      const rId = sampleTripToRoute.get(cols[tIdx]);
      if (!rId) continue;

      const seq = Number(cols[seqIdx]);
      const stopName = stopNameById.get(cols[sIdx]) || "";
      if (!stopName) continue;

      const cur = routeEndpoints.get(rId);
      if (!cur) {
        routeEndpoints.set(rId, {
          firstSeq: seq,
          firstStop: stopName,
          lastSeq: seq,
          lastStop: stopName,
        });
      } else {
        if (seq < cur.firstSeq) {
          cur.firstSeq = seq;
          cur.firstStop = stopName;
        }
        if (seq > cur.lastSeq) {
          cur.lastSeq = seq;
          cur.lastStop = stopName;
        }
      }
    }
  }

  // 4. Build final route label map from routes.txt + real endpoints
  const map = new Map();
  const routesEntry = zip.getEntry("routes.txt");
  if (!routesEntry) return map;

  const lines = routesEntry.getData().toString("utf8").split(/\r?\n/).filter(Boolean);
  const h = parseCsvLine(lines[0]);
  const idIdx = h.indexOf("route_id");
  const shortIdx = h.indexOf("route_short_name");
  const longIdx = h.indexOf("route_long_name");

  for (const line of lines.slice(1)) {
    const cols = parseCsvLine(line);
    const id = cols[idIdx];
    const shortName = cols[shortIdx] || id;
    const longName = cols[longIdx] || "";
    if (!id) continue;

    // Ignore longName if it's just a duplicate of shortName (like "302")
    let destination =
      longName && longName.toUpperCase() !== shortName.toUpperCase()
        ? longName
        : "";

    if (!destination && routeEndpoints.has(id)) {
      const ep = routeEndpoints.get(id);
      destination =
        ep.firstStop === ep.lastStop
          ? `${ep.firstStop} Loop`
          : `${ep.firstStop} ↔ ${ep.lastStop}`;
    }

    const label = destination
      ? `${shortName}: ${destination}`
      : `Route ${shortName}`;

    map.set(id, label);
    map.set(shortName, label);
  }

  console.log(`Loaded ${map.size} Rapid Penang routes with real stops.\n`);
  return map;
}



// Formats "PLW5947" -> "PLW 5947"
function formatPlate(raw) {
  const clean = raw.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  const match = clean.match(/^([A-Z]+)(\d+[A-Z]*)$/);
  return match ? `${match[1]} ${match[2]}` : clean;
}

const routeMap = await loadRouteMap();

console.log("Fetching live Rapid Penang buses...");
const res = await fetch(REALTIME_URL);
if (!res.ok) throw new Error(`GTFS-RT HTTP ${res.status}`);

const feed = GtfsRealtimeBindings.transit_realtime.FeedMessage.decode(
  new Uint8Array(await res.arrayBuffer())
);

const batch = db.batch();

// Upsert Rapid Penang operator
batch.set(
  db.collection("operators").doc("op_rapid_penang"),
  {
    name: "Rapid Penang (Prasarana)",
    region: "Penang",
    source: "data.gov.my",
    updatedAt: FieldValue.serverTimestamp(),
  },
  { merge: true }
);

const seen = new Set();
let count = 0;

for (const entity of feed.entity) {
  if (count >= 50) break;
  const v = entity.vehicle;
  const rawPlate = (v?.vehicle?.licensePlate || v?.vehicle?.id || "").trim();
  if (!rawPlate || rawPlate.toUpperCase().startsWith("RAPID")) continue;

  const plateKey = rawPlate.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  if (seen.has(plateKey)) continue;
  seen.add(plateKey);

  const plateNumber = formatPlate(plateKey);
  const routeId = v.trip?.routeId || "";
  const routeLabel = routeMap.get(routeId) || `Route ${routeId || "Penang"}`;
  const busId = `rp_${plateKey.toLowerCase()}`;

  const lat = v.position?.latitude ?? null;
  const lng = v.position?.longitude ?? null;
  const speedKmh = v.position?.speed != null
    ? Number((v.position.speed * 3.6).toFixed(1))
    : null;

  // Update Bus document (keeps live telemetry for teammates too)
  batch.set(
    db.collection("buses").doc(busId),
    {
      plateNumber,
      plateKey,
      operatorId: "op_rapid_penang",
      operatorName: "Rapid Penang",
      route: routeLabel,
      model: "Scania / Volvo City Bus",
      lastLat: lat,
      lastLng: lng,
      lastSpeedKmh: speedKmh,
      lastSeenAt: FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  // Only create a baseline rating if this bus doesn't already have one
  const ratingRef = db.collection("ratings").doc(busId);
  const existingRating = await ratingRef.get();
  if (!existingRating.exists) {
    batch.set(ratingRef, {
      busId,
      score: 85.0,
      tripsCounted: 5,
      isProvisional: false,
      violationsLast30Days: 0,
      updatedAt: FieldValue.serverTimestamp(),
    });
  }

  console.log(`Queued: ${plateNumber.padEnd(10)} | ${routeLabel}`);
  count++;
}

await batch.commit();
console.log(`\nSynced ${count} Rapid Penang buses with real route names!`);
