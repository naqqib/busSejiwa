# BusSejiwa Rating Algorithm (Bus Rating module)

Owner: Naqqib. Code: `lib/features/rating/rating_engine.dart`, weights in `lib/features/rating/rating_config.dart`.
The same formula is copied in `scripts/rating_engine.mjs` so the demo data script saves the same score the app calculates.

## 1. Idea

Every bus starts at **100**. It only loses points for **speeding**, measured from passengers' phone GPS.
The score is calculated inside the app (proposal 5.2) every time a passenger's ride is saved, and also during the ride after each speeding event.

```
score = 100 - (frequency penalty + duration penalty + magnitude penalty)
```

Score bands (same colours in the app and the dashboard):

| Score | Label |
|---|---|
| 80 to 100 | Safe |
| 60 to 79 | Caution |
| below 60 | Speeding |
| no counted ride | Not rated yet |

## 2. Which rides count

A ride (trip) counts only if all of these are true:

| Rule | Value |
|---|---|
| Ride is finished, or still running (live score) | - |
| Average GPS accuracy | 30 m or better |
| Ride length | at least 90 seconds |
| Ride distance | at least 1 km |
| Ride started within | the last 45 days |

Speeding events of a ride that does not count are ignored. Two passengers on the same bus at the same time are counted as one ride (overlap check).

A bus with fewer than **3** counted rides shows its score as **provisional**.

## 3. Which speeding events count

| Rule | Value |
|---|---|
| Speed above the road limit | yes |
| Impossible speed (GPS error) | above 150 km/h is ignored |
| Limit missing | 60 km/h is used |
| 50% or more over the limit | always counts |
| Under 50% over | counts only if it lasts longer than the grace time |

Grace time by road type (from OpenStreetMap road class):

| Road | Grace time |
|---|---|
| Expressway (motorway) | 180 s |
| Trunk / primary road | 120 s |
| Secondary (state) road | 60 s |
| Other roads | 30 s |

Events less than 30 s apart on different phones are merged into one event.

## 4. Penalties

Each counted event gets a **time weight** so recent rides matter more:

```
weight = 0.5 ^ (days ago / 15)      (half weight every 15 days)
```

Penalties are per 100 km driven (weighted distance, minimum 100 km, so one short ride is not punished too hard):

| Penalty | Formula | Cap |
|---|---|---|
| Frequency | 3 points x weighted events per 100 km | 40 |
| Duration | 0.5 points x weighted minutes over the limit per 100 km | 30 |
| Magnitude | 3 points if 20 to 49% over, 10 points if 50%+ over (weighted, per 100 km) | 30 |

Total penalty is at most 100, so the score stays between 0 and 100.

### Example

One ride, 11 km, one event of 62 km/h in a 30 km/h zone for 17 s, today:

- 107% over, so it counts even though it is short
- frequency = 3 x 1 = 3
- duration = 0.5 x 0.28 min = 0.14
- magnitude = 10
- score = 100 - 13.1 = **86.9**

## 5. Removed from the proposal (agreed with supervisor, VIVA 14/12/2026)

| Proposal item | What we did | Why |
|---|---|---|
| Harsh braking penalty | not used | phone GPS stops and jumps, so it gave false harsh braking |
| High-risk zone (curve) penalty | not used | same GPS accuracy problem, the system now checks the speed limit only |

## 6. Explanation shown to passengers

- "N speeding events in the last 30 days" on the bus page
- "Why this score?" screen: points lost for frequency, duration and magnitude
- Score trend chart (last 12 updates)

## 7. Testing

- `test/rating/rating_engine_test.dart`: every rule above
- `test/test_data/simulated_traces_test.dart`: simulated East-West Highway trips, safe 100 / moderate 71.9 / reckless 29.3
- Live test: Android emulator GPS routes and phone rides (Rapid Penang)