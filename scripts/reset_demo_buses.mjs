// Clean start for the demo:
//  - deletes ALL old trips, violations and ratings
//  - keeps only 30 real buses from data.gov.my (Rapid Penang first),
//    deletes the other real buses and every old test / demo bus
//  - adds the 5 demo buses (3 Rapid Penang + 2 express) with a starting
//    score, like passengers already used the app on them
// Users / accounts are not touched.
// Buses only move when a phone runs Live Speed on them (no fake movement).
//
// Run from the scripts folder:  node reset_demo_buses.mjs
// Needs scripts/serviceAccountKey.json (never commit it).
// Run it ONCE, it uses Firestore quota (free plan: 20k writes/deletes a day).

import fs from "fs";
import { initializeApp, cert } from "firebase-admin/app";
import { getFirestore, Timestamp, GeoPoint } from "firebase-admin/firestore";

const serviceAccount = process.env.FIREBASE_SERVICE_ACCOUNT
  ? JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)
  : JSON.parse(
    fs.readFileSync(new URL("./serviceAccountKey.json", import.meta.url), "utf8")
  );

initializeApp({ credential: cert(serviceAccount) });
const db = getFirestore();

// same list as DemoFleet in lib/core/services/seed_data_service.dart
const OPERATORS = {
  op_transnasional: { name: "Konsortium Bas Ekspres", region: "Peninsular Malaysia", serviceType: "express" },
  op_rapid_penang: { name: "Rapid Penang", region: "Penang", serviceType: "stage" },
};

const BUSES = {
  demo_bus_01: { plateNumber: "WXY 1234", operatorId: "op_transnasional", operatorName: "Konsortium Bas Ekspres", route: "Penang Sentral → TBS Kuala Lumpur (PLUS Highway)", model: "Scania K410IB", busType: "express" },
  demo_bus_04: { plateNumber: "PKV 2101", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Komtar → USM (Gelugor)", model: "Scania K250UB", busType: "stage" },
  demo_bus_05: { plateNumber: "PKV 2102", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Weld Quay → Teluk Bahang", model: "Scania K250UB", busType: "stage" },
  demo_bus_06: { plateNumber: "PKV 2103", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Komtar → Penang Airport (Bayan Lepas)", model: "Scania K250UB", busType: "stage" },
  demo_bus_07: { plateNumber: "WPE 7788", operatorId: "op_transnasional", operatorName: "Konsortium Bas Ekspres", route: "Butterworth → Ipoh Amanjaya (PLUS Highway)", model: "Volvo B11R", busType: "express" },
};

// how many real (data.gov.my) buses to keep
const KEEP_REAL = 30;

// starting scores (penalties add up to 100 - score)
const BASELINES = {
  demo_bus_01: { score: 89, penalties: { frequency: 6, duration: 2, magnitude: 3 }, tripsCounted: 24, violationsLast30Days: 1 },
  demo_bus_04: { score: 76, penalties: { frequency: 12, duration: 6, magnitude: 6 }, tripsCounted: 9, violationsLast30Days: 4 },
  demo_bus_05: { score: 94, penalties: { frequency: 3, duration: 1.5, magnitude: 1.5 }, tripsCounted: 15, violationsLast30Days: 1 },
  demo_bus_06: { score: 82, penalties: { frequency: 9, duration: 4.5, magnitude: 4.5 }, tripsCounted: 11, violationsLast30Days: 2 },
  demo_bus_07: { score: 68, penalties: { frequency: 16, duration: 8, magnitude: 8 }, tripsCounted: 14, violationsLast30Days: 5 },
};

// past rides for the demo buses, so the score, alerts and coaching match.
// violations: [days ago, hour, speed, limit, seconds over, road, road type, lat, lng]
const HISTORY = {
  demo_bus_01: {
    trips: 24, km: 350, maxSpeed: 95, at: [5.3786, 100.4385],
    violations: [
      [6, 15, 98, 90, 40, "PLUS Expressway (E1)", "motorway", 4.6005, 101.0869],
    ],
  },
  demo_bus_04: {
    trips: 9, km: 11, maxSpeed: 66, at: [5.4145, 100.3297],
    violations: [
      [2, 8, 62, 50, 35, "Jalan Sultan Azlan Shah", "primary", 5.3720, 100.3080],
      [5, 18, 57, 50, 25, "Jalan Masjid Negeri", "secondary", 5.3975, 100.3110],
      [11, 8, 66, 50, 45, "Jalan Sultan Azlan Shah", "primary", 5.3655, 100.3055],
      [19, 17, 55, 50, 20, "Jalan Anson", "secondary", 5.4165, 100.3245],
    ],
  },
  demo_bus_05: {
    trips: 15, km: 18, maxSpeed: 54, at: [5.4189, 100.3378],
    violations: [
      [9, 7, 54, 50, 20, "Jalan Tanjung Bungah", "secondary", 5.4655, 100.2790],
    ],
  },
  demo_bus_06: {
    trips: 11, km: 16, maxSpeed: 58, at: [5.2971, 100.2770],
    violations: [
      [4, 8, 63, 50, 30, "Jalan Tun Dr Awang", "primary", 5.3150, 100.2860],
      [13, 18, 61, 50, 25, "Jalan Sultan Azlan Shah", "primary", 5.3520, 100.3010],
    ],
  },
  demo_bus_07: {
    trips: 14, km: 160, maxSpeed: 96, at: [4.5975, 101.0901],
    violations: [
      [1, 9, 112, 90, 60, "PLUS Expressway (E1)", "motorway", 4.9800, 100.6900],
      [3, 16, 104, 90, 45, "PLUS Expressway (E1)", "motorway", 5.1500, 100.5300],
      [8, 10, 99, 90, 30, "PLUS Expressway (E1)", "motorway", 4.7600, 100.9300],
      [15, 15, 108, 90, 50, "PLUS Expressway (E1)", "motorway", 4.6900, 101.0300],
      [22, 11, 97, 90, 25, "PLUS Expressway (E1)", "motorway", 5.0500, 100.6200],
    ],
  },
};

function severityFor(speed, limit) {
  const over = (speed - limit) / limit;
  if (over >= 0.5) return "critical";
  if (over >= 0.2) return "danger";
  return "warning";
}

// firestore batches max out at 500 writes
async function deleteRefs(refs) {
  for (let i = 0; i < refs.length; i += 400) {
    const batch = db.batch();
    refs.slice(i, i + 400).forEach((r) => batch.delete(r));
    await batch.commit();
  }
}

async function wipe(name, keep = () => false) {
  const snap = await db.collection(name).get();
  const refs = snap.docs.filter((d) => !keep(d.id)).map((d) => d.ref);
  await deleteRefs(refs);
  console.log(`  ${name}: deleted ${refs.length}`);
}

async function main() {
  console.log("Deleting old trips, violations and ratings...");
  await wipe("trips");
  await wipe("violations");
  await wipe("ratings");

  // keep: 30 real data.gov.my buses (Rapid Penang first) + our 5 demo buses
  const busSnap = await db.collection("buses").get();
  const isReal = (d) =>
    !d.id.startsWith("demo_bus_") &&
    (d.data().dataSource === "data.gov.my" || /^(rp_|rkl_|jb_)/.test(d.id));
  const real = busSnap.docs
    .filter(isReal)
    .sort((a, b) => {
      // rapid penang (rp_) first, then the rest by id
      const pa = a.id.startsWith("rp_") ? 0 : 1;
      const pb = b.id.startsWith("rp_") ? 0 : 1;
      return pa - pb || a.id.localeCompare(b.id);
    });
  const keepIds = new Set(real.slice(0, KEEP_REAL).map((d) => d.id));
  const gone = busSnap.docs.filter((d) => !BUSES[d.id] && !keepIds.has(d.id));
  await deleteRefs(gone.map((d) => d.ref));
  console.log(`  buses: deleted ${gone.length}`);
  console.log(`  buses: kept ${keepIds.size} real + ${Object.keys(BUSES).length} demo`);

  // operators only our old seeds made and no bus uses any more
  const usedOps = new Set(
    busSnap.docs.filter((d) => !gone.includes(d)).map((d) => d.data().operatorId)
  );
  Object.values(BUSES).forEach((b) => usedOps.add(b.operatorId));
  const opSnap = await db.collection("operators").get();
  const oldOps = opSnap.docs.filter(
    (d) => d.data().source === "seeded_demo" && !usedOps.has(d.id)
  );
  await deleteRefs(oldOps.map((d) => d.ref));
  console.log(`  operators: deleted ${oldOps.length} unused demo operator(s)`);

  console.log("Adding the 5 demo buses...");
  const now = Timestamp.now();
  const batch = db.batch();
  for (const [id, data] of Object.entries(OPERATORS)) {
    // merge so we don't wipe fields a synced operator already has
    batch.set(db.collection("operators").doc(id), { ...data, updatedAt: now }, { merge: true });
  }
  for (const [id, data] of Object.entries(BUSES)) {
    batch.set(db.collection("buses").doc(id), {
      ...data,
      plateKey: data.plateNumber.replace(/[^A-Za-z0-9]/g, "").toUpperCase(),
      serviceType: data.busType,
      permitStatus: "Active",
      inspectionStatus: "Passed",
      isComplianceSimulated: true,
      dataSource: "seeded_demo",
      createdAt: now,
    });
  }
  for (const [id, b] of Object.entries(BASELINES)) {
    batch.set(db.collection("ratings").doc(id), {
      busId: id,
      ...b,
      trend: [{ date: now, score: b.score }],
      updatedAt: now,
    });
  }
  await batch.commit();

  console.log("Adding past rides for the demo buses...");
  const writes = [];
  const day = 24 * 60 * 60 * 1000;
  for (const [busId, h] of Object.entries(HISTORY)) {
    const vByTrip = {};
    // one trip per violation (same day), the rest spread over 44 days
    h.violations.forEach((v, i) => { vByTrip[i] = v; });
    for (let n = 0; n < h.trips; n++) {
      const v = vByTrip[n];
      const daysAgo = v ? v[0] : Math.round(44 - (44 * n) / h.trips);
      const start = new Date(Date.now() - daysAgo * day);
      start.setHours(v ? v[1] : (n % 2 ? 17 : 8), 0, 0, 0);
      const mins = Math.max(20, Math.round((h.km / 40) * 60));
      const tripRef = db.collection("trips").doc(`demo_${busId}_${String(n).padStart(2, "0")}`);
      writes.push([tripRef, {
        busId,
        userId: "demo_passenger",
        startTime: Timestamp.fromDate(start),
        endTime: Timestamp.fromDate(new Date(start.getTime() + mins * 60000)),
        status: "completed",
        distanceKm: h.km,
        maxSpeedKmh: v ? v[2] : h.maxSpeed - 8,
        avgSpeedKmh: 35,
        avgGpsAccuracyM: 8,
        violationCount: v ? 1 : 0,
        harshEventCount: 0,
        lastLocation: null,
        lastSpeedKmh: 0,
        seededDemo: true,
      }]);
      if (v) {
        const at = new Date(start.getTime() + 10 * 60000);
        writes.push([db.collection("violations").doc(`demo_${busId}_v${n}`), {
          tripId: tripRef.id,
          busId,
          userId: "demo_passenger",
          timestamp: Timestamp.fromDate(at),
          location: new GeoPoint(v[7], v[8]),
          speedKmh: v[2],
          limitKmh: v[3],
          durationSec: v[4],
          severity: severityFor(v[2], v[3]),
          roadName: v[5],
          highRiskZone: false,
          roadClass: v[6],
          seededDemo: true,
        }]);
      }
    }
  }
  for (let i = 0; i < writes.length; i += 400) {
    const b = db.batch();
    writes.slice(i, i + 400).forEach(([ref, data]) => b.set(ref, data));
    await b.commit();
  }
  console.log(`  ${writes.length} trip/violation docs added`);

  console.log(`Done: ${Object.keys(BUSES).length} demo buses with scores + real data.gov.my buses (not rated yet).`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});