-- Control Center fixture. The reference clock is 2026-10-21 12:00:00 UTC
-- (passed to every function as p_now); all rows are placed relative to it.
--
-- Installations (latest reported attributes):
--   i1 Android TV build on a Xiaomi MIBOX4, LK, 0.7.10-beta.4, account U1, seen 30 s ago
--   i2 Android Mobile on a Samsung SM-S928B, no country, 0.7.9, signed out, seen 1 h ago
--   i3 Windows, US, "v0.7.9+4210", account U1, seen 3 d ago
--   i4 "android" (ambiguous label), country XX, blank version, seen 10 d ago
--   i5 Android Mobile build on TV hardware (Google, no model), GB, seen 35 d ago,
--      signed out now but U3 was signed in on it once
--   i6 macOS, DE, 0.7.10-beta.4, account U2, first seen 4 d ago, seen 2 min ago
--   i8 Linux, LK, 0.8.0-beta.1, first and last seen 1 h ago, no sessions
create temporary table cc_ids (name text primary key, id uuid not null);
insert into cc_ids values
  ('i1', '00000000-0000-4000-8000-000000000001'),
  ('i2', '00000000-0000-4000-8000-000000000002'),
  ('i3', '00000000-0000-4000-8000-000000000003'),
  ('i4', '00000000-0000-4000-8000-000000000004'),
  ('i5', '00000000-0000-4000-8000-000000000005'),
  ('i6', '00000000-0000-4000-8000-000000000006'),
  ('i8', '00000000-0000-4000-8000-000000000008'),
  ('U1', '10000000-0000-4000-8000-000000000001'),
  ('U2', '10000000-0000-4000-8000-000000000002'),
  ('U3', '10000000-0000-4000-8000-000000000003');

create function pg_temp.id(p_name text) returns uuid language sql stable
as $$ select id from cc_ids where name = p_name $$;
create function pg_temp.t(p_offset interval) returns timestamptz language sql immutable
as $$ select timestamptz '2026-10-21 12:00:00+00' + p_offset $$;

insert into auth.users (id, email) values
  (pg_temp.id('U1'), 'u1@example.test'),
  (pg_temp.id('U2'), 'u2@example.test'),
  (pg_temp.id('U3'), 'u3@example.test');

insert into public.orvix_analytics_installations
  (installation_id, user_id, first_seen_at, last_seen_at, country_code, platform, os_version, locale,
   app_version, build_number, is_tv, device_manufacturer, device_model, device_type)
values
  (pg_temp.id('i1'), pg_temp.id('U1'), pg_temp.t('-40 days'), pg_temp.t('-30 seconds'), 'LK', 'Android TV',
   '9', 'si-LK', '0.7.10-beta.4', '4230', true, 'Xiaomi', 'MIBOX4', 'TV'),
  (pg_temp.id('i2'), null, pg_temp.t('-10 days'), pg_temp.t('-1 hour'), null, 'Android Mobile',
   '14', 'en-US', '0.7.9', '4223', false, 'samsung', 'SM-S928B', 'Mobile'),
  (pg_temp.id('i3'), pg_temp.id('U1'), pg_temp.t('-20 days'), pg_temp.t('-3 days'), 'US', 'Windows',
   '"Windows 11 Pro" 10.0 (Build 22631)', 'en-US', 'v0.7.9+4210', '4210', false, null, null, 'Desktop'),
  (pg_temp.id('i4'), null, pg_temp.t('-10 days'), pg_temp.t('-10 days'), 'XX', 'android',
   null, null, ' ', null, false, null, null, null),
  (pg_temp.id('i5'), null, pg_temp.t('-60 days'), pg_temp.t('-35 days'), 'GB', 'Android Mobile',
   '12', 'en-GB', '0.7.10-beta.4', '4230', false, 'Google', null, 'TV'),
  (pg_temp.id('i6'), pg_temp.id('U2'), pg_temp.t('-4 days'), pg_temp.t('-2 minutes'), 'DE', 'macOS',
   'Version 15.1 (Build 24B83)', 'de-DE', '0.7.10-beta.4', '4230', false, null, null, 'Desktop'),
  (pg_temp.id('i8'), null, pg_temp.t('-1 hour'), pg_temp.t('-1 hour'), 'LK', 'Linux',
   null, 'en-LK', '0.8.0-beta.1', '1', false, null, null, 'Desktop');

-- Sessions. Durations (start to last message, capped at 24 h):
--   s1 870, s2 60, s3 300, s4 0, s5 7200, s6 1800, s9 600, s10 3600, s11 86400 (capped from 48 h)
-- s7 started 35 d ago (outside 30 d); s8 starts in the future.
insert into public.orvix_analytics_sessions
  (session_id, installation_id, user_id, started_at, last_heartbeat_at, ended_at, is_foreground,
   country_code, platform, app_version, build_number)
values
  ('20000000-0000-4000-8000-000000000001', pg_temp.id('i1'), pg_temp.id('U1'),
   pg_temp.t('-15 minutes'), pg_temp.t('-30 seconds'), null, true, 'LK', 'Android TV', '0.7.10-beta.4', '4230'),
  ('20000000-0000-4000-8000-000000000002', pg_temp.id('i2'), null,
   pg_temp.t('-61 minutes'), pg_temp.t('-60 minutes'), pg_temp.t('-60 minutes'), true, null, 'Android Mobile', '0.7.9', '4223'),
  ('20000000-0000-4000-8000-000000000003', pg_temp.id('i2'), null,
   pg_temp.t('-10 minutes'), pg_temp.t('-5 minutes'), null, true, null, 'Android Mobile', '0.7.9', '4223'),
  ('20000000-0000-4000-8000-000000000004', pg_temp.id('i6'), pg_temp.id('U2'),
   pg_temp.t('-2 minutes'), pg_temp.t('-2 minutes'), null, true, 'DE', 'macOS', '0.7.10-beta.4', '4230'),
  ('20000000-0000-4000-8000-000000000005', pg_temp.id('i3'), pg_temp.id('U1'),
   pg_temp.t('-3 days -2 hours'), pg_temp.t('-3 days'), null, false, 'US', 'Windows', 'v0.7.9+4210', '4210'),
  ('20000000-0000-4000-8000-000000000006', pg_temp.id('i1'), pg_temp.id('U1'),
   pg_temp.t('-2 days'), pg_temp.t('-2 days +30 minutes'), pg_temp.t('-2 days +30 minutes'), true, 'LK', 'Android TV', '0.7.9', '4223'),
  ('20000000-0000-4000-8000-000000000007', pg_temp.id('i5'), pg_temp.id('U3'),
   pg_temp.t('-35 days'), pg_temp.t('-35 days +1 hour'), null, false, 'GB', 'Android Mobile', '0.7.10-beta.4', '4230'),
  ('20000000-0000-4000-8000-000000000008', pg_temp.id('i2'), null,
   pg_temp.t('+1 hour'), pg_temp.t('+1 hour'), null, true, null, 'Android Mobile', '0.7.9', '4223'),
  ('20000000-0000-4000-8000-000000000009', pg_temp.id('i1'), pg_temp.id('U1'),
   pg_temp.t('-20 minutes'), pg_temp.t('-10 minutes'), null, false, 'LK', 'Android TV', '0.7.10-beta.4', '4230'),
  ('20000000-0000-4000-8000-000000000010', pg_temp.id('i3'), null,
   timestamptz '2026-10-19 23:30:00+00', timestamptz '2026-10-20 00:30:00+00', null, false, 'US', 'Windows', '0.7.9', '4210'),
  ('20000000-0000-4000-8000-000000000011', pg_temp.id('i6'), pg_temp.id('U2'),
   pg_temp.t('-3 days'), pg_temp.t('-1 day'), null, false, 'DE', 'macOS', '0.7.10-beta.4', '4230');

insert into public.orvix_analytics_events
  (installation_id, session_id, event_name, event_category, occurred_at)
values
  (pg_temp.id('i1'), '20000000-0000-4000-8000-000000000001', 'app_resumed', 'app', pg_temp.t('-1 hour')),
  (pg_temp.id('i1'), '20000000-0000-4000-8000-000000000001', 'app_resumed', 'app', pg_temp.t('-2 hours')),
  (pg_temp.id('i2'), '20000000-0000-4000-8000-000000000003', 'app_resumed', 'app', pg_temp.t('-3 days')),
  (pg_temp.id('i6'), '20000000-0000-4000-8000-000000000004', 'auth_signed_in', 'account', pg_temp.t('-2 minutes')),
  (pg_temp.id('i3'), null, 'app_resumed', 'app', pg_temp.t('-40 days'));

-- Errors: e1, e2, e3 differ only in a number (one issue; e3 is 40 d old).
insert into public.orvix_analytics_errors
  (installation_id, session_id, error_type, message, stack, fatal, platform, app_version, occurred_at)
values
  (pg_temp.id('i1'), '20000000-0000-4000-8000-000000000001', 'PlatformException',
   'Playback failed for id 123', 'at player.dart:10', false, 'Android TV', '0.7.10-beta.4', pg_temp.t('-1 hour')),
  (pg_temp.id('i2'), null, 'PlatformException',
   'Playback failed for id 456', null, false, 'Android Mobile', '0.7.9', pg_temp.t('-2 days')),
  (pg_temp.id('i3'), null, 'PlatformException',
   'Playback failed for id 7', null, false, 'Windows', '0.7.9', pg_temp.t('-40 days')),
  (pg_temp.id('i6'), null, 'StateError',
   'Bad state: x', 'at main.dart:1', true, 'macOS', '0.7.10-beta.4', pg_temp.t('-10 minutes'));
