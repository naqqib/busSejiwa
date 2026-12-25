// Clean start for the demo:
//  - deletes ALL old trips, violations and ratings
//  - keeps every real bus from data.gov.my (they just become "not rated",
//    so the app only lists them after a passenger scans one and rides)
//  - deletes every other bus (old demo buses like JDT 9012, test buses)
//  - adds the 3 demo buses (2 Rapid Penang + 1 express) with a starting
//    score, like passengers already used the app on them
// Users / accounts are not touched.
//
// Run from the scripts folder:  node reset_demo_buses.mjs
// Needs scripts/serviceAccountKey.json (never commit it).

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
};

// starting scores (penalties add up to 100 - score)
const BASELINES = {
  demo_bus_01: { score: 89, penalties: { frequency: 6, duration: 2, magnitude: 3 }, tripsCounted: 24, violationsLast30Days: 1 },
  demo_bus_04: { score: 76, penalties: { frequency: 12, duration: 6, magnitude: 6 }, tripsCounted: 9, violationsLast30Days: 4 },
  demo_bus_05: { score: 94, penalties: { frequency: 3, duration: 1.5, magnitude: 1.5 }, tripsCounted: 15, violationsLast30Days: 1 },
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

  // keep: real data.gov.my buses + our 3 demo buses. delete the rest.
  const busSnap = await db.collection("buses").get();
  const gone = busSnap.docs.filter((d) => {
    if (BUSES[d.id]) return false;
    // old demo buses (JDT 9012, PNQ 5678...) go, even if labelled data.gov.my
    if (d.id.startsWith("demo_bus_")) return true;
    const data = d.data();
    const real = data.dataSource === "data.gov.my" || /^(rp_|rkl_|jb_)/.test(d.id);
    return !real;
  });
  await deleteRefs(gone.map((d) => d.ref));
  console.log(`  buses: deleted ${gone.length} non-real bus(es)` +
    (gone.length ? ` (${gone.map((d) => d.data().plateNumber || d.id).join(", ")})` : ""));
  console.log(`  buses: kept ${busSnap.size - gone.length} (real data + demo)`);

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

  console.log("Adding the 3 demo buses...");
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