import GtfsRealtimeBindings from "gtfs-realtime-bindings";

const URL =
  "https://api.data.gov.my/gtfs-realtime/vehicle-position/prasarana?category=rapid-bus-penang";

console.log("Fetching live Rapid Penang buses from data.gov.my...");

const res = await fetch(URL);
if (!res.ok) {
  throw new Error(`HTTP ${res.status}: ${res.statusText}`);
}

const buffer = await res.arrayBuffer();
const feed = GtfsRealtimeBindings.transit_realtime.FeedMessage.decode(
  new Uint8Array(buffer)
);

console.log(`Found ${feed.entity.length} live buses right now!\n`);

for (const entity of feed.entity.slice(0, 10)) {
  const v = entity.vehicle;
  if (!v) continue;

  const plate = v.vehicle?.licensePlate || v.vehicle?.id || "N/A";
  const routeId = v.trip?.routeId || "Unknown";
  const lat = v.position?.latitude ?? 0;
  const lng = v.position?.longitude ?? 0;
  const speedKmh = (v.position?.speed ?? 0) * 3.6; // m/s -> km/h

  console.log(
    `Plate: ${plate.padEnd(12)} | Route: ${routeId.padEnd(8)} | ` +
      `Speed: ${speedKmh.toFixed(1).padStart(5)} km/h | ` +
      `GPS: (${lat.toFixed(5)}, ${lng.toFixed(5)})`
  );
}
