# 🚌 BusSejiwa — Malaysian Bus Safety Companion

**BusSejiwa** is a Flutter + Firebase mobile application developed for **CAT304 (Group 20, Universiti Sains Malaysia)**. It empowers Malaysian bus passengers to check a bus's live safety rating before boarding, scan onboard QR codes, monitor speeding violations, and access real Malaysian public bus data powered by Malaysia's Official Open Data API (`data.gov.my`).

---

## ✨ Key Features

* **Plate-Number Lookup & QR Scanning:** Search any Malaysian bus plate (case- and space-insensitive) or scan a bus QR code using the live viewfinder scanner (`mobile_scanner`).
* **Real-Time Safety Ratings:** Live Firestore-backed safety scores (`0–100`) color-coded into **Safe (≥80)**, **Caution (60–79)**, and **High Risk (<60)** tiers, alongside recent speeding violation logs.
* **Live Quick Check Carousel:** Horizontal peeking carousel on the Home screen streaming real buses and live safety ratings from Cloud Firestore.
* **Persistent Search History:** Automatically saves the 5 most recently searched bus plates locally via `shared_preferences`.
* **Real Malaysian Open Transit Data:** Integrates **Rapid Penang**, **Rapid KL**, and **BAS.MY Johor Bahru** live GTFS-Realtime & GTFS-Static feeds from `api.data.gov.my`.
* **Authentication & Emerald Safety UI:** Email/Password and native Google Sign-In (`firebase_auth` + `google_sign_in`), animated welcome & onboarding flows, and custom micro-interactions.

---

## 🛠️ Tech Stack

| Layer | Technology |
| :--- | :--- |
| **Frontend** | Flutter (Dart), Material 3 |
| **Authentication** | Firebase Auth, Google Sign-In |
| **Database** | Cloud Firestore (Real-time Streams, Composite Indexes, Security Rules) |
| **QR & Local Storage** | `mobile_scanner`, `shared_preferences` |
| **Open Data Sync** | Node.js (`.mjs`), `gtfs-realtime-bindings`, `adm-zip`, `firebase-admin` |
| **Public Transit Data** | Malaysia Official Open API (`api.data.gov.my` — CC BY 4.0) |

---

## 🗄️ Firestore Collections

* `users/{uid}` — Passenger, operator, and admin user profiles
* `operators/{operatorId}` — Bus operators (e.g., Rapid Penang, Rapid KL, BAS.MY Johor, Express operators)
* `buses/{busId}` — Bus records (`plateNumber`, `plateKey`, `operatorId`, `operatorName`, `route`, `model`, live telemetry)
* `ratings/{busId}` — Aggregated safety score (`score`, `tripsCounted`, `isProvisional`, `violationsLast30Days`)
* `violations/{violationId}` — Speeding violation records indexed by `busId` + `timestamp DESC`
* `trips/{tripId}` — Passenger trip logs indexed by `busId` + `status` + `startTime DESC`

---

## 🚀 Getting Started

### 1. Prerequisites
* Flutter SDK (`3.x`)
* Firebase CLI (`firebase-tools`)
* Node.js (`18+`, optional — only needed to run the `data.gov.my` sync script)

### 2. Install & Run the App
```bash
flutter pub get
flutter run
