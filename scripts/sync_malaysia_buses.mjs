import dns from "dns";
dns.setDefaultResultOrder("ipv4first");

import fs from "fs";
import AdmZip from "adm-zip";
import { initializeApp, cert } from "firebase-admin/app";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import GtfsRealtimeBindings from "gtfs-realtime-bindings";

const serviceAccount = process.env.FIREBASE_SERVICE_ACCOUNT
  ? JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)
  : JSON.parse(
      fs.readFileSync(new URL("./serviceAccountKey.json", import.meta.url), "utf8")
    );


initializeApp({ credential: cert(serviceAccount) });
const db = getFirestore();

const FEEDS = [
  {
    prefix: "rp",
    operatorId: "op_rapid_penang",
    operatorName: "Rapid Penang",
    fullOperatorName: "Rapid Penang (Prasarana)",
    region: "Penang",
    model: "Scania / Volvo City Bus",
    limit: 25,
    staticUrl:
      "https://api.data.gov.my/gtfs-static/prasarana?category=rapid-bus-penang",
    realtimeUrl:
      "https://api.data.gov.my/gtfs-realtime/vehicle-position/prasarana?category=rapid-bus-penang",
  },
  {
    prefix: "rkl",
    operatorId: "op_rapid_kl",
    operatorName: "Rapid KL",
    fullOperatorName: "Rapid KL (Prasarana)",
    region: "Kuala Lumpur & Selangor",
    model: "Scania / MAN City Bus",
    limit: 20,
    staticUrl:
      "https://api.data.gov.my/gtfs-static/prasarana?category=rapid-bus-kl",
    realtimeUrl:
      "https://api.data.gov.my/gtfs-realtime/vehicle-position/prasarana?category=rapid-bus-kl",
  },
  {
    prefix: "jb",
    operatorId: "op_mybas_johor",
    operatorName: "BAS.MY Johor Bahru",
    fullOperatorName: "BAS.MY Johor Bahru (APAD)",
    region: "Johor",
    model: "BAS.MY Stage Bus",
    limit: 15,
    staticUrl: "https://api.data.gov.my/gtfs-static/mybas-johor",
    realtimeUrl:
      "https://api.data.gov.my/gtfs-realtime/vehicle-position/mybas-johor",
  },
];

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

function formatPlate(raw) {
  const clean = raw.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  const match = clean.match(/^([A-Z]+)(\d+[A-Z]*)$/);
  return match ? `${match[1]} ${match[2]}` : clean;
}

async function loadRouteMap(staticUrl) {
  const res = await fetch(staticUrl);
  if (!res.ok) throw new Error(`GTFS Static HTTP ${res.status}`);

  const zip = new AdmZip(Buffer.from(await res.arrayBuffer()));

  const stopNameById = new Map();
  const stopsEntry = zip.getEntry("stops.txt");
  if (stopsEntry) {
    const lines = stopsEntry.getData().toString("utf8").split(/\r?\n/).filter(Boolean);
    const h = parseCsvLine(lines[0]);
    const idIdx = h.indexOf("stop_id");
    const nameIdx = h.indexOf("stop_name");
    for (const line of lines.slice(1)) {
      const cols = parseCsvLine(line);
      if (cols[idIdx] && cols[nameIdx]) stopNameById.set(cols[idIdx], cols[nameIdx]);
    }
  }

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
      if (cols[rIdx] && cols[tIdx] && !seenRoutes.has(cols[rIdx])) {
        seenRoutes.add(cols[rIdx]);
        sampleTripToRoute.set(cols[tIdx], cols[rIdx]);
      }
    }
  }

  const routeEndpoints = new Map();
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

  return map;
}

async function syncFeed(cfg) {
  console.log(`\n=== Syncing ${cfg.operatorName} (${cfg.region}) ===`);
  const routeMap = await loadRouteMap(cfg.staticUrl);

  const res = await fetch(cfg.realtimeUrl);
  if (!res.ok) throw new Error(`GTFS-RT HTTP ${res.status}`);

  const feed = GtfsRealtimeBindings.transit_realtime.FeedMessage.decode(
    new Uint8Array(await res.arrayBuffer())
  );

  const batch = db.batch();

  // Upsert operator
  batch.set(
    db.collection("operators").doc(cfg.operatorId),
    {
      name: cfg.fullOperatorName,
      region: cfg.region,
      source: "data.gov.my",
      updatedAt: FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  const seen = new Set();
  let count = 0;

  for (const entity of feed.entity) {
    if (count >= cfg.limit) break;
    const v = entity.vehicle;
    const rawPlate = (v?.vehicle?.licensePlate || v?.vehicle?.id || "").trim();
    if (!rawPlate || rawPlate.toUpperCase().startsWith("RAPID")) continue;

    const plateKey = rawPlate.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
    if (seen.has(plateKey)) continue;
    seen.add(plateKey);

    const plateNumber = formatPlate(plateKey);
    const routeId = v.trip?.routeId || "";
    const routeLabel = routeMap.get(routeId) || `Route ${routeId || cfg.region}`;
    const busId = `${cfg.prefix}_${plateKey.toLowerCase()}`;

    const lat = v.position?.latitude ?? null;
    const lng = v.position?.longitude ?? null;
    // data.gov.my bus feeds already report speed in km/h (not m/s).
    // Filter out negative values or raw GPS spikes above 110 km/h.
    const rawSpeed = v.position?.speed;
    const speedKmh =
      rawSpeed != null && rawSpeed >= 0 && rawSpeed <= 110
        ? Number(rawSpeed.toFixed(1))
        : rawSpeed != null
          ? 0
          : null;


    batch.set(
      db.collection("buses").doc(busId),
      {
        plateNumber,
        plateKey,
        operatorId: cfg.operatorId,
        operatorName: cfg.operatorName,
        route: routeLabel,
        model: cfg.model,
        busType: "stage",
        lastLat: lat,
        lastLng: lng,
        lastSpeedKmh: speedKmh,
        lastSeenAt: FieldValue.serverTimestamp(),
      },
      { merge: true }
    );

    const ratingRef = db.collection("ratings").doc(busId);
    const existingRating = await ratingRef.get();
    if (!existingRating.exists || existingRating.data()?.score === 85.0) {
      batch.set(ratingRef, {
        busId,
        score: 100.0,
        tripsCounted: 0,
        isProvisional: true,
        violationsLast30Days: 0,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }


    console.log(`  [${cfg.prefix.toUpperCase()}] ${plateNumber.padEnd(10)} | ${routeLabel}`);
    count++;
  }

  await batch.commit();
  console.log(`Synced ${count} live ${cfg.operatorName} buses.`);
  return count;
}

let total = 0;
for (const cfg of FEEDS) {
  try {
    total += await syncFeed(cfg);
  } catch (err) {
    console.error(`Skipped ${cfg.operatorName}: ${err.message}`);
  }
}

console.log(`\nDone! Total real Malaysian buses synced: ${total}`);
