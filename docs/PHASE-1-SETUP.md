# BizTrack Phase 1 database setup

## Project safety
The connected Supabase account did not expose a project clearly identified as BizTrack during implementation. Do not apply this migration to another product's project. Confirm the target project ref and its migration history first.

## Prerequisites
- Supabase CLI installed and authenticated.
- A dedicated BizTrack development project (not production).
- PostgreSQL 17-compatible Supabase database.

## Apply
1. Review the migration SQL and verify the target project.
2. Link the CLI to the BizTrack project.
3. Run `supabase migration list` and inspect existing schema/migration history.
4. Apply with `supabase db push` only after confirming the target and backup state.
5. Run `supabase test db`.

## Configuration
Copy `.env.example` to local `.env.local`; fill only the project URL and publishable key. Never put a service-role/secret key in a Vite environment variable.

## Important scope notes
This migration establishes schema, initial policies, profile bootstrap, workspace creation and owner-controlled inventory activation. Invitation acceptance/revocation, permission administration, transactional financial reversals, full audit triggers, sync mutation processing, attachment storage policies, and end-to-end identity-switched RLS tests remain follow-up work. Do not treat this migration as production-ready until those items and the negative RLS tests are implemented and run.
