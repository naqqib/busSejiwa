// past rides for the 5 demo buses (like passengers already used the app)
// violations: [days ago, hour, speed, limit, seconds over, road, road type, lat, lng]
// note: under 50% over the limit only counts if it lasts past the grace time
// (motorway 180s, primary 120s, secondary 60s, others 30s), same as the app

export const HISTORY = {
  // WXY 1234 express, mostly good
  demo_bus_01: {
    trips: 8, km: 350, maxSpeed: 95, kmh: 80,
    violations: [
      [6, 15, 112, 90, 240, "PLUS Expressway (E1)", "motorway", 4.6005, 101.0869],
      [17, 10, 108, 90, 200, "PLUS Expressway (E1)", "motorway", 4.3100, 101.1500],
      [3, 20, 140, 90, 60, "PLUS Expressway (E1)", "motorway", 4.8500, 100.7400],
    ],
  },
  // PKV 2101 rapid penang, speeds quite a lot (caution)
  demo_bus_04: {
    trips: 9, km: 11, maxSpeed: 66, kmh: 30,
    violations: [
      [2, 8, 64, 50, 150, "Jalan Sultan Azlan Shah", "primary", 5.3720, 100.3080],
      [5, 18, 62, 50, 90, "Jalan Masjid Negeri", "secondary", 5.3975, 100.3110],
      [11, 8, 66, 50, 180, "Jalan Sultan Azlan Shah", "primary", 5.3655, 100.3055],
      [19, 17, 61, 50, 75, "Jalan Anson", "secondary", 5.4165, 100.3245],
      [7, 22, 78, 50, 40, "Jalan Sultan Azlan Shah", "primary", 5.3600, 100.3040],
    ],
  },
  // PKV 2102 rapid penang, safe
  demo_bus_05: {
    trips: 15, km: 18, maxSpeed: 54, kmh: 30,
    violations: [
      [9, 7, 58, 50, 70, "Jalan Tanjung Bungah", "secondary", 5.4655, 100.2790],
    ],
  },
  // PKV 2103 rapid penang, a bit fast sometimes
  demo_bus_06: {
    trips: 11, km: 16, maxSpeed: 58, kmh: 30,
    violations: [
      [4, 8, 63, 50, 140, "Jalan Tun Dr Awang", "primary", 5.3150, 100.2860],
      [13, 18, 61, 50, 130, "Jalan Sultan Azlan Shah", "primary", 5.3520, 100.3010],
      [8, 7, 59, 50, 70, "Jalan Bayan Lepas", "secondary", 5.2990, 100.2700],
    ],
  },
  // WPE 7788 express, speeds often on the highway
  demo_bus_07: {
    trips: 7, km: 160, maxSpeed: 96, kmh: 80,
    violations: [
      [1, 9, 138, 90, 90, "PLUS Expressway (E1)", "motorway", 4.9800, 100.6900],
      [3, 16, 115, 90, 300, "PLUS Expressway (E1)", "motorway", 5.1500, 100.5300],
      [8, 10, 136, 90, 80, "PLUS Expressway (E1)", "motorway", 4.7600, 100.9300],
      [15, 15, 118, 90, 260, "PLUS Expressway (E1)", "motorway", 4.6900, 101.0300],
      [5, 11, 142, 90, 120, "PLUS Expressway (E1)", "motorway", 5.0500, 100.6200],
      [11, 14, 140, 90, 100, "PLUS Expressway (E1)", "motorway", 4.8200, 100.8100],
    ],
  },
};

const DAY = 24 * 60 * 60 * 1000;

// one ride a day: violation rides on their day, the rest spread over 44 days
export function buildHistory(busId, h, now = new Date()) {
  const vDays = new Set(h.violations.map((v) => v[0]));
  const free = [];
  for (let d = 44; d >= 1 && free.length < 44; d--) if (!vDays.has(d)) free.push(d);
  const others = h.trips - h.violations.length;
  const pick = [];
  for (let i = 0; i < others; i++) pick.push(free[Math.floor((i * free.length) / others)]);

  const mins = Math.max(20, Math.round((h.km / h.kmh) * 60));
  const trips = [];
  const violations = [];
  const plan = [
    ...h.violations.map((v) => ({ day: v[0], hour: v[1], v })),
    ...pick.map((day, i) => ({ day, hour: i % 2 ? 17 : 8, v: null })),
  ].sort((a, b) => b.day - a.day);

  plan.forEach(({ day, hour, v }, n) => {
    const start = new Date(now.getTime() - day * DAY);
    start.setHours(hour, 0, 0, 0);
    const id = `demo_${busId}_${String(n).padStart(2, "0")}`;
    trips.push({
      id, start, end: new Date(start.getTime() + mins * 60000),
      km: h.km, accuracy: 8, maxSpeed: v ? v[2] : h.maxSpeed - 8, hasViolation: !!v,
    });
    if (v) {
      violations.push({
        id: `demo_${busId}_v${n}`, tripId: id,
        at: new Date(start.getTime() + 10 * 60000),
        speed: v[2], limit: v[3], sec: v[4], road: v[5], roadClass: v[6],
        lat: v[7], lng: v[8],
      });
    }
  });
  return { trips, violations };
}