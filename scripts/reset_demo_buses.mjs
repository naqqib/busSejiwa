// Clean start for the demo:
//  - deletes ALL old trips, violations and ratings
//  - keeps only 30 real buses from data.gov.my (Rapid Penang first),
//    deletes the other real buses and every old test / demo bus
//  - adds the 5 demo buses (3 Rapid Penang + 2 express) with past rides,
//    and their score is calculated with the SAME formula as the app
//    (rating_engine.mjs), so the next real ride just adds on top
// Users / accounts are not touched.
// Buses only move when a phone runs Live Speed on them (no fake movement).
//
// Run from the scripts folder:  node reset_demo_buses.mjs
// Needs scripts/serviceAccountKey.json (never commit it).
// Run it ONCE, it uses Firestore quota (free plan: 20k writes/deletes a day).

import fs from "fs";
import { initializeApp, cert } from "firebase-admin/app";
import { getFirestore, Timestamp, GeoPoint } from "firebase-admin/firestore";
import { rate } from "./rating_engine.mjs";
import { HISTORY, buildHistory } from "./demo_history.mjs";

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
  await batch.commit();

  console.log("Adding past rides + scores for the demo buses...");
  const writes = [];
  const nowDate = new Date();
  for (const [busId, h] of Object.entries(HISTORY)) {
    const { trips, violations } = buildHistory(busId, h, nowDate);
    for (const t of trips) {
      writes.push([db.collection("trips").doc(t.id), {
        busId,
        userId: "demo_passenger",
        startTime: Timestamp.fromDate(t.start),
        endTime: Timestamp.fromDate(t.end),
        status: "completed",
        distanceKm: t.km,
        maxSpeedKmh: t.maxSpeed,
        avgSpeedKmh: h.kmh,
        avgGpsAccuracyM: t.accuracy,
        violationCount: t.hasViolation ? 1 : 0,
        harshEventCount: 0,
        lastLocation: null,
        lastSpeedKmh: 0,
        seededDemo: true,
      }]);
    }
    for (const v of violations) {
      writes.push([db.collection("violations").doc(v.id), {
        tripId: v.tripId,
        busId,
        userId: "demo_passenger",
        timestamp: Timestamp.fromDate(v.at),
        location: new GeoPoint(v.lat, v.lng),
        speedKmh: v.speed,
        limitKmh: v.limit,
        durationSec: v.sec,
        severity: severityFor(v.speed, v.limit),
        roadName: v.road,
        highRiskZone: false,
        roadClass: v.roadClass,
        seededDemo: true,
      }]);
    }
    // score from the same formula as the app, so it matches after the next ride
    const r = rate(trips, violations, nowDate);
    // past scores for the trend chart: same formula, using only the rides
    // that had happened by each date (4, 3, 2, 1 weeks ago, then today)
    const DAY = 24 * 60 * 60 * 1000;
    const trend = [];
    for (const weeksAgo of [4, 3, 2, 1]) {
      const at = new Date(nowDate.getTime() - weeksAgo * 7 * DAY);
      const past = rate(
        trips.filter((t) => t.end <= at),
        violations.filter((v) => v.at <= at),
        at
      );
      if (past.tripsCounted > 0) trend.push({ date: Timestamp.fromDate(at), score: past.score });
    }
    trend.push({ date: Timestamp.fromDate(nowDate), score: r.score });
    writes.push([db.collection("ratings").doc(busId), {
      busId,
      score: r.score,
      penalties: r.penalties,
      tripsCounted: r.tripsCounted,
      violationsLast30Days: r.violationsLast30Days,
      trend,
      updatedAt: Timestamp.fromDate(nowDate),
    }]);
    console.log(`  ${BUSES[busId].plateNumber}: score ${r.score} (${r.tripsCounted} rides, ${violations.length} speeding)`);
  }
  for (let i = 0; i < writes.length; i += 400) {
    const b = db.batch();
    writes.slice(i, i + 400).forEach(([ref, data]) => b.set(ref, data));
    await b.commit();
  }
  console.log(`  ${writes.length} docs added`);

  console.log(`Done: ${Object.keys(BUSES).length} demo buses with scores + real data.gov.my buses (not rated yet).`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});