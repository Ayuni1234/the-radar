-- ============================================================
-- Migration 0007 — Bounty capture metadata & submission slots
-- (idempotent)
--
-- Before a recorded clip is uploaded, the camera operator confirms the
-- jersey color/number and the match period/half. Those structured details
-- stay attached to the bounty row so scouts can verify the footage.
-- Also adds the slot counters that drive the "Full for now" badge.
-- ============================================================

alter table public.stream_bounties
  add column if not exists jersey_color text,
  add column if not exists jersey_number text,
  add column if not exists match_period text,
  add column if not exists max_submissions int not null default 3,
  add column if not exists submission_count int not null default 0;
