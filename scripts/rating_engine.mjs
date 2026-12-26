// same formula as lib/features/rating/rating_engine.dart (keep them in sync!)
// used by reset_demo_buses.mjs so the saved demo score = what the app calculates

export const CONFIG = {
  baseScore: 100,
  halfLifeDays: 15,
  windowDays: 45,
  minExposureKm: 100,
  maxGpsAccuracyM: 30,
  maxRealSpeedKmh: 150,
  minTripMinutes: 1.5,
  minTripDistanceKm: 1,
  fallbackLimitKmh: 60,
  grace: { motorway: 180, main: 120, state: 60, normal: 30 },
  frequencyWeight: 3, frequencyCap: 40,
  durationWeight: 0.5, durationCap: 30,
  fastPercent: 20, fastPoints: 3,
  dangerPercent: 50, dangerPoints: 10,
  magnitudeCap: 30,
};

const DAY = 24 * 60 * 60 * 1000;
const round1 = (x) => Math.round(x * 10) / 10;

function graceSec(roadClass, limit) {
  let road = roadClass ? roadClass.toLowerCase() : null;
  if (road && road.endsWith("_link")) road = road.slice(0, -5);
  if (road === "motorway") return CONFIG.grace.motorway;
  if (road === "trunk" || road === "primary") return CONFIG.grace.main;
  if (road === "secondary") return CONFIG.grace.state;
  if (road === null) {
    if (limit >= 90) return CONFIG.grace.motorway;
    if (limit >= 80) return CONFIG.grace.main;
  }
  return CONFIG.grace.normal;
}

const decay = (ms) => (ms <= 0 ? 1 : Math.pow(0.5, ms / DAY / CONFIG.halfLifeDays));

// trips: {id, start, end, km, accuracy}  violations: {tripId, at, speed, limit, sec, roadClass}
// (dates are JS Date). assumes trips dont overlap, demo history is one ride a day
export function rate(trips, violations, now = new Date()) {
  const windowStart = now.getTime() - CONFIG.windowDays * DAY;
  const last30 = now.getTime() - 30 * DAY;

  const ok = new Map();
  for (const t of trips) {
    if (t.start.getTime() < windowStart) continue;
    const mins = (t.end - t.start) / 60000;
    if (t.accuracy > CONFIG.maxGpsAccuracyM || mins < CONFIG.minTripMinutes ||
        t.km < CONFIG.minTripDistanceKm) continue;
    ok.set(t.id, t);
  }
  let weightedKm = 0;
  for (const t of ok.values()) weightedKm += decay(now - t.start) * t.km;

  let freq = 0, minutes = 0, mag = 0, recent = 0;
  for (const v of violations) {
    if (!ok.has(v.tripId) || v.at.getTime() < windowStart || v.speed > CONFIG.maxRealSpeedKmh) continue;
    const limit = v.limit > 0 ? v.limit : CONFIG.fallbackLimitKmh;
    const excess = ((v.speed - limit) / limit) * 100;
    const counts = excess > 0 &&
      (excess >= CONFIG.dangerPercent || v.sec >= graceSec(v.roadClass, limit));
    if (!counts) continue;
    const w = decay(now - v.at);
    if (v.at.getTime() >= last30) recent++;
    freq += w;
    minutes += (w * v.sec) / 60;
    mag += w * (excess >= CONFIG.dangerPercent ? CONFIG.dangerPoints
      : excess >= CONFIG.fastPercent ? CONFIG.fastPoints : 0);
  }

  const per100 = Math.max(weightedKm, CONFIG.minExposureKm) / 100;
  const penalties = {
    frequency: round1(Math.min(CONFIG.frequencyCap, (freq / per100) * CONFIG.frequencyWeight)),
    duration: round1(Math.min(CONFIG.durationCap, (minutes / per100) * CONFIG.durationWeight)),
    magnitude: round1(Math.min(CONFIG.magnitudeCap, mag / per100)),
  };
  // same as dart: score from the unrounded total
  const total =
    Math.min(CONFIG.frequencyCap, (freq / per100) * CONFIG.frequencyWeight) +
    Math.min(CONFIG.durationCap, (minutes / per100) * CONFIG.durationWeight) +
    Math.min(CONFIG.magnitudeCap, mag / per100);
  const score = round1(Math.min(CONFIG.baseScore, Math.max(0, CONFIG.baseScore - total)));
  return { score, penalties, tripsCounted: ok.size, violationsLast30Days: recent };
}