# ICDL Attendance & Management Portal

## System Architecture
- **Framework:** Flutter (Web & Android)
- **Backend / Database:** Supabase (Auth, PostgreSQL, Row Level Security)
- **Primary Roles:**
  - `super_admin`: Full administrative control over campus geofence (10.0m), subjects & modules, faculty management, attendance & leave oversight, and immutable audit logs.
  - `teacher`: Institutional email/password Supabase authentication, 10m high-precision geofenced check-in, leave notice submission with mandatory reason, assigned subjects view, and attendance history.

## Coding Guidelines
- Maintain high-contrast Green & White branding (`#047857` / `#10B981`) with pitch-dark text in Light Mode.
- Support first-class Obsidian & Emerald Dark Mode.
- Ensure strict 10-meter Haversine geofence calculation.
- Never re-introduce hardcoded/dummy accounts or mock data in production paths.
