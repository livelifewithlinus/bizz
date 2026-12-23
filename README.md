# BizTrack

A mobile-first business activity tracker for recording sales, expenses and general activity.

## Current MVP
- Responsive dashboard with sales, expenses, net position and entry counts.
- Quick entry for sales, expenses and activities.
- Search and filter entries.
- CSV export.
- Configurable display currency and workspace label.
- Optional inventory module switch.
- Installable PWA shell and basic offline app-shell caching.
- Entries are persisted in browser local storage.

## Important limitations
This first deployed MVP is **single-device and local-only**. It does not yet include authentication, multi-business cloud workspaces, employee invitations and permissions, shared records, server-side reports, or automatic cross-device/offline-to-cloud synchronization. Browser storage can be cleared and must not be treated as a secure backup. Do not use this version as the sole source of important financial records.

## Run locally
```bash
npm install
npm run dev
```

## Build
```bash
npm run build
```

## Production architecture still required
The next phase should connect Supabase Auth and PostgreSQL with strict Row Level Security, owner-managed membership permissions, invitation flows, business-scoped custom forms and records, optional inventory tables, audit events, and an IndexedDB-backed sync queue with idempotent server writes. Configure secrets only in Vercel environment variables; never commit them to Git.
