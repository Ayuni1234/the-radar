-- ============================================================
-- Migration 0008 — QA seed bounties for the OPEN BOUNTIES board
-- (re-runnable / idempotent)
--
-- Adds 5 realistic test bounties around Limbe, Buea, Tiko, Douala and
-- Kumba with distinct scout names, varied Pi rewards and GPS pitch pins.
-- Together with the existing accepted "Ayuni • Limbe" bounty they give
-- the board a mix of Most needed, Claimed and Full for now cards.
--
-- Every row carries seed_batch = 'qa_bounty_board' and is_seed = true so
-- it can be removed before production:
--
--   delete from public.stream_bounties
--    where seed_batch = 'qa_bounty_board';
--
-- (Optional follow-up once the QA batch is gone:)
--   alter table public.stream_bounties
--     drop column if exists is_seed,
--     drop column if exists seed_batch;
--
-- RLS: seeded rows are inserted by the migration role (bypasses RLS).
-- The existing "bounties are readable" policy lets every user read them,
-- the poster owns them (poster_profile_id = the QA poster profile), and
-- signed-in camera operators can accept the funded ones through the
-- existing "streamers update assigned bounties" policy. No new policies
-- are needed.
-- ============================================================

alter table public.stream_bounties
  add column if not exists is_seed boolean not null default false,
  add column if not exists seed_batch text;

create index if not exists stream_bounties_seed_batch_idx
  on public.stream_bounties (seed_batch)
  where seed_batch is not null;

do $$
declare
  v_owner uuid;
begin
  -- Attach the batch to an existing profile so the poster FK is valid.
  -- Prefer the existing "Ayuni" account; fall back to the oldest profile.
  select id into v_owner
    from public.profiles
   where username = 'Ayuni'
   order by created_at
   limit 1;
  if v_owner is null then
    select id into v_owner
      from public.profiles
     order by created_at
     limit 1;
  end if;
  if v_owner is null then
    raise notice 'Skipping qa_bounty_board seed: no profiles exist yet';
    return;
  end if;

  insert into public.stream_bounties (
    id, poster_profile_id, poster_name, title, brief,
    area_name, venue_name,
    latitude, longitude, venue_latitude, venue_longitude,
    amount_pi, duration_minutes, kickoff_at, status,
    streamer_profile_id, streamer_name,
    jersey_color, jersey_number, match_period,
    max_submissions, submission_count,
    is_seed, seed_batch, created_at
  ) values
    -- Buea — Most needed, 25 π, 90 min
    (
      '7a000001-0000-4000-8000-000000000001',
      v_owner, 'Ngwa Delphine',
      'Buea derby — pitch-side stream of #10',
      'Stream the full Buea derby from the halfway line. Focus on the '
        || 'number 10 between the lines. Phone gimbal if you have one. '
        || 'Kickoff Saturday 15:30 local.',
      'Buea — Molyko',
      'Buea Municipal Stadium, pitch 1',
      4.1527, 9.2410, 4.1560, 9.2380,
      25, 90, now() + interval '2 days 4 hours', 'funded',
      null, null,
      null, null, null,
      3, 0,
      true, 'qa_bounty_board', now() - interval '5 hours'
    ),
    -- Limbe — Most needed, 18 π, 60 min
    (
      '7a000002-0000-4000-8000-000000000002',
      v_owner, 'Fon Alfred',
      'Limbe youth cup — 60 min match tape',
      'Need a clean 60-minute capture of the Limbe youth cup opener. '
        || 'Behind the goal or main stand is fine. Upload before the '
        || 'evening so clips are ready for review.',
      'Limbe — Middle Farms',
      'Limbe Middle Farms Stadium',
      4.0227, 9.1992, 4.0175, 9.2035,
      18, 60, now() + interval '1 day 6 hours', 'funded',
      null, null,
      null, null, null,
      3, 0,
      true, 'qa_bounty_board', now() - interval '4 hours'
    ),
    -- Tiko — Claimed, 32 π, 75 min
    (
      '7a000003-0000-4000-8000-000000000003',
      v_owner, 'Ewane Grace',
      'Tiko league fixture — tactical camera',
      'Accepted by a local operator. Keeping the card visible so the '
        || 'claimed state can be checked on the board.',
      'Tiko — Town Green',
      'Tiko Town Green, centre pitch',
      4.0786, 9.3600, 4.0760, 9.3570,
      32, 75, now() + interval '1 day 9 hours', 'accepted',
      null, 'Ewane Grace',
      'Yellow', '8', 'Second half',
      3, 1,
      true, 'qa_bounty_board', now() - interval '6 hours'
    ),
    -- Douala — Full for now, 45 π, 90 min
    (
      '7a000004-0000-4000-8000-000000000004',
      v_owner, 'Mballa Jean-Pierre',
      'Douala U19 showcase — two camera slots filled',
      'Both camera slots for this showcase are filled. New slots may '
        || 'open if a capture is declined.',
      'Douala — Bepanda',
      'Stade Bepanda, annex pitch',
      4.0511, 9.7679, 4.0570, 9.7560,
      45, 90, now() + interval '3 days 2 hours', 'funded',
      null, null,
      null, null, null,
      2, 2,
      true, 'qa_bounty_board', now() - interval '7 hours'
    ),
    -- Kumba — Full for now, 55 π, 120 min
    (
      '7a000005-0000-4000-8000-000000000005',
      v_owner, 'Ashu Collins',
      'Kumba regional final — full 120 min broadcast',
      'The single camera slot is taken for now. This card stays visible '
        || 'in the muted Full for now state.',
      'Kumba — Fiango',
      'Kumba Municipal Stadium',
      4.6363, 9.4390, 4.6400, 9.4380,
      55, 120, now() + interval '4 days 3 hours', 'funded',
      null, null,
      null, null, null,
      1, 1,
      true, 'qa_bounty_board', now() - interval '8 hours'
    )
  on conflict (id) do update set
    poster_profile_id = excluded.poster_profile_id,
    poster_name = excluded.poster_name,
    title = excluded.title,
    brief = excluded.brief,
    area_name = excluded.area_name,
    venue_name = excluded.venue_name,
    latitude = excluded.latitude,
    longitude = excluded.longitude,
    venue_latitude = excluded.venue_latitude,
    venue_longitude = excluded.venue_longitude,
    kickoff_at = excluded.kickoff_at,
    status = excluded.status,
    streamer_name = excluded.streamer_name,
    jersey_color = excluded.jersey_color,
    jersey_number = excluded.jersey_number,
    match_period = excluded.match_period,
    max_submissions = excluded.max_submissions,
    submission_count = excluded.submission_count,
    is_seed = true,
    seed_batch = 'qa_bounty_board';
end
$$;
