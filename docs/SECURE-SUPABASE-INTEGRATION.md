# BizTrack Supabase integration and release gate

## Isolation model

BizTrack owns the `biztrack` schema and uses `biztrack_private` for non-API authorization helpers. The existing application's `public` tables are not moved, altered, or queried by BizTrack. BizTrack deliberately does not install a trigger on shared `auth.users`; profile rows are created only by BizTrack RPCs.

The project-level Supabase Auth pool is shared. A Supabase user identity can therefore sign in to both applications. Tenant data and application permissions remain separate.

## Shared-project migration history

The connected database already contains two rental-application migrations that are not part of this repository. Matching, explicitly documented no-op history placeholders exist in the local migration directory so local BizTrack resets can start cleanly without copying or replaying the rental application's DDL. The already-applied BizTrack schema-boundary migration is also represented. Do not replace those placeholders with guessed rental SQL.

## Before applying to the connected project

1. Confirm the project is the intended shared project and take a verified database backup.
2. In Supabase Dashboard → Project Settings → API → Exposed schemas, add `biztrack`. Do not remove `public` or `graphql_public`; those may be used by the existing application.
3. Do not expose `biztrack_private`.
4. Configure Vercel environment variables `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY`. Never use a secret/service-role key in a browser variable.
5. Apply migrations only after the local CI database reset and pgTAP suite pass. The current migration is under active review and has not been applied to the connected project.

## Client integration

- `src/lib/supabase.js` creates a browser client scoped to `biztrack`.
- `src/main.jsx` now uses Supabase Auth for sign-in/sign-up, loads the user's workspaces, supports workspace switching, and reads entries from the tenant-scoped `biztrack.entries` table.
- Quick Entry writes to IndexedDB first, then calls the `sync_entry` RPC when online. Pending outbox records are restored on startup even without connectivity.
- The existing local-only preview remains available only when Supabase environment variables are absent. Cloud mode does not write the dashboard's entry list to localStorage.
- Invitation acceptance/management UI, employee permission controls, cloud inventory settings, and production email delivery are not yet connected.

## Offline protocol

The client creates a stable record UUID and mutation UUID and writes the mutation to IndexedDB before sync. The server checks current membership and permission, uses a transaction advisory lock for duplicate mutation delivery, writes the entry and sync receipt in one transaction, and returns the canonical server row. Financial reversals are append-only and update the original entry status in the same transaction.

## Validation required before deployment

- Supabase local database reset applies every migration cleanly.
- pgTAP tests pass.
- Frontend production build passes.
- Identity-switched RLS tests cover owner, authorized employee, restricted employee, suspended employee and unrelated user.
- Invitation acceptance verifies email match, expiry, revocation, replay and single-business membership.
- Reversal tests cover duplicate reversal, invalid entry, unauthorized user and concurrent attempts.
- Sync tests cover duplicate request, concurrent delivery, record-ID collision, permission loss before sync and offline retry.
- Existing application's tables, auth configuration and public API behavior are regression-tested.

Until these gates pass, keep the change on its feature branch and do not deploy it to production.
