// Clean start for the demo: deletes ALL trips, violations and ratings, every
// bus and operator that is not in the demo fleet (old Rapid / data.gov.my
// data), then adds the 10 demo buses (5 Rapid + 5 express).
// Users / accounts are not touched.
//
// Run from the scripts folder:  node reset_demo_buses.mjs
// Needs scripts/serviceAccountKey.json (never commit it).

import fs from "fs";
import { initializeApp, cert } from "firebase-admin/app";
import { getFirestore, Timestamp } from "firebase-admin/firestore";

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
  op_usm_charter: { name: "Utara Liner Express", region: "Northern & East Coast", serviceType: "express" },
  op_causeway_link: { name: "Selatan Trans", region: "Johor & Klang Valley", serviceType: "express" },
  op_rapid_penang: { name: "Rapid Penang", region: "Penang", serviceType: "stage" },
  op_rapid_kl: { name: "Rapid KL", region: "Kuala Lumpur & Selangor", serviceType: "stage" },
};

const BUSES = {
  demo_bus_01: { plateNumber: "WXY 1234", operatorId: "op_transnasional", operatorName: "Konsortium Bas Ekspres", route: "Penang Sentral → TBS Kuala Lumpur (PLUS Highway)", model: "Scania K410IB", busType: "express" },
  demo_bus_02: { plateNumber: "PNQ 5678", operatorId: "op_usm_charter", operatorName: "Utara Liner Express", route: "Jertih → Tanjung Malim (East-West Highway)", model: "Volvo B11R", busType: "express" },
  demo_bus_03: { plateNumber: "JDT 9012", operatorId: "op_causeway_link", operatorName: "Selatan Trans", route: "TBS Kuala Lumpur → Larkin Sentral (PLUS Highway)", model: "Hino RM2P", busType: "express" },
  demo_bus_04: { plateNumber: "PKA 4521", operatorId: "op_usm_charter", operatorName: "Utara Liner Express", route: "Butterworth → Kota Bharu (East-West Highway)", model: "Scania K410IB", busType: "express" },
  demo_bus_05: { plateNumber: "WTA 7788", operatorId: "op_transnasional", operatorName: "Konsortium Bas Ekspres", route: "TBS Kuala Lumpur → Kuantan Sentral (LPT Expressway)", model: "Volvo B11R", busType: "express" },
  demo_bus_06: { plateNumber: "PKV 2101", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Komtar → USM (Gelugor)", model: "Scania K250UB", busType: "stage" },
  demo_bus_07: { plateNumber: "PKV 2102", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Weld Quay → Teluk Bahang", model: "Scania K250UB", busType: "stage" },
  demo_bus_08: { plateNumber: "PKV 2103", operatorId: "op_rapid_penang", operatorName: "Rapid Penang", route: "Penang Sentral → Komtar (Penang Bridge)", model: "Volvo B8RLE", busType: "stage" },
  demo_bus_09: { plateNumber: "WUP 3201", operatorId: "op_rapid_kl", operatorName: "Rapid KL", route: "Pasar Seni → Mid Valley", model: "Scania K250UB", busType: "stage" },
  demo_bus_10: { plateNumber: "WUP 3202", operatorId: "op_rapid_kl", operatorName: "Rapid KL", route: "KL Sentral → Bangsar South", model: "MAN NL323F", busType: "stage" },
};

// baseline scores for the 3 featured buses (same as demo_bus_presets.dart)
const BASELINES = {
  demo_bus_01: { score: 89, penalties: { frequency: 6, duration: 2, magnitude: 3 }, tripsCounted: 24, violationsLast30Days: 1 },
  demo_bus_02: { score: 94, penalties: { frequency: 4.5, duration: 1.5, magnitude: 0 }, tripsCounted: 12, violationsLast30Days: 1 },
  demo_bus_03: { score: 46, penalties: { frequency: 24, duration: 10, magnitude: 20 }, tripsCounted: 6, violationsLast30Days: 9 },
};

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
  console.log("Deleting old data...");
  await wipe("trips");
  await wipe("violations");
  await wipe("ratings");
  await wipe("buses", (id) => Boolean(BUSES[id]));
  await wipe("operators", (id) => Boolean(OPERATORS[id]));

  console.log("Adding the demo fleet...");
  const now = Timestamp.now();
  const batch = db.batch();
  for (const [id, data] of Object.entries(OPERATORS)) {
    batch.set(db.collection("operators").doc(id), { ...data, source: "seeded_demo", updatedAt: now });
  }
  // no merge, so old live fields (lastSeenAt, lastLat...) are cleared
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
      ...b,
      trend: [{ date: now, score: b.score }],
      updatedAt: now,
    });
  }
  await batch.commit();
  console.log(`Done: ${Object.keys(BUSES).length} buses, ${Object.keys(BASELINES).length} baseline scores, no trips or violations.`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});