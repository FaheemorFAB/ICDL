# ICDL Attendance & Management Portal

Role-based attendance and shift management portal for the **Islamic Centre of Dawah & Learning (ICDL)** across Android and Web.

## Latest Focus

**The latest focus of this repository is to improve UI/UX** — refining the interface to be clean, human, minimalistic, and responsive across mobile and desktop:

- Circular one-tap shift check-in controls (**Red** until marked -> **Green** once verified within the 10m campus geofence) for **Fajr**, **Asr**, and **Maghrib** shifts
- Concise typographic role badges (**`T`** for Teacher, **`M`** for Manager)
- Single credential-based login screen with automatic role routing (`Super Admin`, `Manager`, `Teacher`)
- Fractional daily attendance tracking (`markedShifts / scheduledShifts`) across KPIs, timelines, and daily status lists
- Cohesive Sanctuary Light Mode & Obsidian Dark Mode theming with khatam star background, bundled `Amiri` & `Plus Jakarta Sans` typography, collapsible desktop navigation, and theme-matched mobile drawers
- Closed-app pre-shift reminders (`-15m`) and 3-sheet Excel (`.xls`) reporting

## Architecture

- **Frontend / Mobile (`mobile/`):** Flutter (Web & Android)
- **Backend & Auth (`supabase_*.sql`):** Supabase (Auth, PostgreSQL, Row Level Security, RPC geofence validation)
- **Serverless Push & Sync (`netlify/`):** Netlify Functions (Web Push & Android background sync)

## Verification

```sh
cd mobile
flutter analyze
flutter test
```
