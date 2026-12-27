# 🚌 BusSejiwa — Malaysian Bus Safety Companion

**BusSejiwa** is a Flutter + Firebase mobile application developed for **CAT304 (Group 20, Universiti Sains Malaysia)**. It lets Malaysian bus passengers check a bus's safety rating before boarding, scan onboard QR codes and get speeding alerts. Speed comes from the passenger's own phone GPS, so a bus only shows as live when a passenger on it has Live Speed on.

---

## ✨ Key Features

* **Plate-Number Lookup & QR Scanning:** Search any Malaysian bus plate (case- and space-insensitive) or scan a bus QR code using the live viewfinder scanner (`mobile_scanner`).
* **Real-Time Safety Ratings:** Live Firestore-backed safety scores (`0–100`) color-coded into **Safe (≥80)**, **Caution (60–79)**, and **Speeding (<60)** tiers, alongside recent speeding violation logs.
* **Live Quick Check Carousel:** Horizontal peeking carousel on the Home screen streaming real buses and live safety ratings from Cloud Firestore.
* **Persistent Search History:** Automatically saves the 5 most recently searched bus plates locally via `shared_preferences`.
* **Bus Data:** 30 real buses imported once from data.gov.my (no auto sync) + 5 demo buses (PKV 2101, PKV 2102, PKV 2103 Rapid Penang; WXY 1234, WPE 7788 express). Demo plates are made up. Reset with `node scripts/reset_demo_buses.mjs` (run once, never on demo day).
* **Live Score:** the score drops during the ride after a speeding event (ride must reach 90 s and 1 km). Rating rules: `docs/rating_algorithm.md`.
* **Authentication & Emerald Safety UI:** Email/Password and native Google Sign-In (`firebase_auth` + `google_sign_in`), animated welcome & onboarding flows, and custom micro-interactions.

---

## 🛠️ Tech Stack

| Layer | Technology |
| :--- | :--- |
| **Frontend** | Flutter (Dart), Material 3 |
| **Authentication** | Firebase Auth, Google Sign-In |
| **Database** | Cloud Firestore (Real-time Streams, Composite Indexes, Security Rules) |
| **QR & Local Storage** | `mobile_scanner`, `shared_preferences` |
| **Admin Script** | Node.js (`.mjs`), `firebase-admin` (`scripts/reset_demo_buses.mjs`) |
| **Speed Data** | Passenger phone GPS (`geolocator`) + OpenStreetMap road limits |

---

## 🗄️ Firestore Collections

* `users/{uid}` — Passenger, operator, and admin user profiles
* `operators/{operatorId}` — Bus operators (Rapid Penang, Konsortium Bas Ekspres and the data.gov.my operators)
* `buses/{busId}` — Bus records (`plateNumber`, `plateKey`, `operatorId`, `operatorName`, `route`, `model`, live telemetry)
* `ratings/{busId}` — Aggregated safety score (`score`, `tripsCounted`, `isProvisional`, `violationsLast30Days`)
* `violations/{violationId}` — Speeding violation records indexed by `busId` + `timestamp DESC`
* `trips/{tripId}` — Passenger trip logs indexed by `busId` + `status` + `startTime DESC`

---

## 🚀 Getting Started

### 1. Prerequisites
* Flutter SDK (`3.x`)
* Firebase CLI (`firebase-tools`)
* Node.js (`18+`, optional — only needed to run `scripts/reset_demo_buses.mjs`)

### 2. Install & Run the App
```bash
flutter pub get
flutter run
```