-- ============================================================
-- Migration 0009 — Operator release requests on bounties
--
-- The camera operator cannot call the poster-only `release_bounty` RPC.
-- Instead they stamp `release_requested_at` on their assigned live bounty
-- so the scout sees the request in the Review tab and releases the Pi
-- escrow. The existing "streamers update assigned bounties" RLS policy
-- already allows this update; no new policy is needed.
--
-- Re-runnable (idempotent).
-- ============================================================

alter table public.stream_bounties
  add column if not exists release_requested_at timestamptz;

comment on column public.stream_bounties.release_requested_at is
  'Set when the assigned camera operator requests escrow release; only the poster approves via release_bounty.';
