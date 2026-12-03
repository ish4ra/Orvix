-- Expected values are computed by hand from fixture.sql (see its comments).
create function pg_temp.check(p_label text, p_actual jsonb, p_expected jsonb) returns void
language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception '%: expected %, got %', p_label, p_expected, p_actual;
  end if;
end;
$$;
create function pg_temp.now() returns timestamptz language sql immutable
as $$ select timestamptz '2026-10-21 12:00:00+00' $$;

-- Normalization helpers.
select pg_temp.check('platform labels',
  jsonb_build_array(public.orvix_cc_platform('Android TV'), public.orvix_cc_platform('android-tv'),
    public.orvix_cc_platform(' Android Mobile '), public.orvix_cc_platform('android'),
    public.orvix_cc_platform(null), public.orvix_cc_platform('MacOS'), public.orvix_cc_platform('IOS')),
  '["Android TV", "Android TV", "Android Mobile", "Unknown", "Unknown", "macOS", "iOS"]');
select pg_temp.check('version keys',
  jsonb_build_array(public.orvix_cc_version_key('v0.7.9+4210'), public.orvix_cc_version_key(' 0.7.10-beta.4 '),
    public.orvix_cc_version_key('+42'), public.orvix_cc_version_key(' '), public.orvix_cc_version_key(null)),
  '["0.7.9", "0.7.10-beta.4", null, null, null]');
select pg_temp.check('countries',
  jsonb_build_array(public.orvix_cc_country('LK'), public.orvix_cc_country('XX'), public.orvix_cc_country(null)),
  '["LK", null, null]');
select pg_temp.check('fingerprint ignores numbers and ids',
  to_jsonb(public.orvix_cc_error_fingerprint('E', 'id 1 at 0xff 00000000-0000-4000-8000-000000000001')
           = public.orvix_cc_error_fingerprint('E', 'id 22 at 0x1a 00000000-0000-4000-8000-0000000000ff')),
  'true');
select pg_temp.check('fingerprint separates types',
  to_jsonb(public.orvix_cc_error_fingerprint('A', 'x') = public.orvix_cc_error_fingerprint('B', 'x')),
  'false');

-- Activity.
create temporary table r_activity as select public.orvix_cc_activity(pg_temp.now()) as v;
select pg_temp.check('activity counts',
  (select jsonb_build_object(
     'total', v->'installations_total', '5m', v->'active_5m', '24h', v->'active_24h',
     '7d', v->'active_7d', '30d', v->'active_30d', 'new24h', v->'new_installations_24h',
     'new7d', v->'new_installations_7d', 'new30d', v->'new_installations_30d',
     'online', v->'online_sessions', 'online_inst', v->'online_installations',
     'accounts', v->'signed_in_accounts_30d', 'sessions_total', v->'sessions_total',
     'sessions_30d', v->'sessions_30d', 'errors_30d', v->'errors_30d', 'fatal_30d', v->'fatal_errors_30d')
   from r_activity),
  '{"total": 7, "5m": 2, "24h": 4, "7d": 5, "30d": 6, "new24h": 1, "new7d": 2, "new30d": 5,
    "online": 2, "online_inst": 2, "accounts": 2, "sessions_total": 11, "sessions_30d": 9,
    "errors_30d": 3, "fatal_30d": 1}');
-- Durations sorted: 0 60 300 600 870 1800 3600 7200 86400.
-- avg 100830/9 = 11203.3; median 870; p90 = 7200 + 0.2 * 79200 = 23040.
select pg_temp.check('session stats', (select v->'session_stats' from r_activity),
  '{"sessions": 9, "avg_seconds": 11203, "median_seconds": 870, "p90_seconds": 23040,
    "single_message_sessions": 1, "ended_explicitly": 2, "capped_sessions": 1, "future_timestamps": 1}');
select pg_temp.check('daily length and bounds',
  (select jsonb_build_array(jsonb_array_length(v->'daily'), v->'daily'->0->'day', v->'daily'->29->'day',
     v->'windows'->'daily_first_day', v->'windows'->'daily_timezone') from r_activity),
  '[30, "2026-09-22", "2026-10-21", "2026-09-22", "UTC"]');
select pg_temp.check('daily points',
  (select jsonb_object_agg(d->>'day', jsonb_build_array(d->'active_installations', d->'sessions_started',
     d->'new_installations', d->'errors'))
   from r_activity, jsonb_array_elements(v->'daily') d
   where d->>'day' in ('2026-10-17', '2026-10-18', '2026-10-19', '2026-10-20', '2026-10-21')),
  '{"2026-10-17": [0, 0, 1, 0], "2026-10-18": [2, 2, 0, 0], "2026-10-19": [3, 2, 0, 1],
    "2026-10-20": [1, 0, 0, 0], "2026-10-21": [3, 5, 1, 2]}');
select pg_temp.check('daily totals over the window',
  (select jsonb_build_array(sum((d->>'sessions_started')::int), sum((d->>'errors')::int))
   from r_activity, jsonb_array_elements(v->'daily') d),
  '[9, 3]');

-- Population (30 days: i1 i2 i3 i4 i6 i8).
create temporary table r_pop as select public.orvix_cc_population(pg_temp.now(), 30) as v;
select pg_temp.check('population size', (select jsonb_build_array(v->'installations', v->'signed_in_installations') from r_pop),
  '[6, 3]');
select pg_temp.check('population platforms',
  (select jsonb_object_agg(p->>'platform', p->'installations') from r_pop, jsonb_array_elements(v->'by_platform') p),
  '{"Android TV": 1, "Android Mobile": 1, "Windows": 1, "Unknown": 1, "macOS": 1, "Linux": 1}');
select pg_temp.check('population countries', (select v->'by_country' from r_pop),
  '[{"country": "LK", "installations": 2}, {"country": null, "installations": 2},
    {"country": "DE", "installations": 1}, {"country": "US", "installations": 1}]');
select pg_temp.check('population versions', (select v->'by_version_platform' from r_pop),
  '[{"version": "0.7.10-beta.4", "platform": "Android TV", "installations": 1},
    {"version": "0.7.10-beta.4", "platform": "macOS", "installations": 1},
    {"version": "0.7.9", "platform": "Android Mobile", "installations": 1},
    {"version": "0.7.9", "platform": "Windows", "installations": 1},
    {"version": "0.8.0-beta.1", "platform": "Linux", "installations": 1},
    {"version": null, "platform": "Unknown", "installations": 1}]');
select pg_temp.check('population quality', (select v->'quality' from r_pop),
  '{"unknown_platform": 1, "unknown_platform_labels": ["android"], "unknown_country": 2,
    "missing_version": 1, "form_factor_mismatch": 0, "tv_flag_inconsistent": 0,
    "android_without_model": 0, "future_last_seen": 0}');
select pg_temp.check('all-time quality',
  (select jsonb_build_array(v->'installations', v->'quality'->'form_factor_mismatch', v->'quality'->'android_without_model')
   from (select public.orvix_cc_population(pg_temp.now(), null) as v) x),
  '[7, 1, 1]');
select pg_temp.check('devices keep raw values',
  (select d from r_pop, jsonb_array_elements(v->'by_device') d where d->>'model' = 'SM-S928B'),
  '{"platform": "Android Mobile", "manufacturer": "samsung", "model": "SM-S928B", "device_type": "Mobile", "installations": 1}');

-- Versions. 0.7.10-beta.4 ran on i1, i5, i6 (i5 only 35 d ago); 0.7.9 on i1, i2, i3.
create temporary table r_versions as select public.orvix_cc_versions(pg_temp.now()) as v;
select pg_temp.check('version reach',
  (select jsonb_object_agg(coalesce(r->>'version', 'null'), jsonb_build_array(r->'installations_ever',
     r->'installations_30d', r->'sessions_total', r->'first_seen_at', r->'last_seen_at'))
   from r_versions, jsonb_array_elements(v->'reach') r),
  jsonb_build_object(
    '0.7.10-beta.4', jsonb_build_array(3, 2, 5, to_jsonb(pg_temp.t('-35 days')), to_jsonb(pg_temp.t('-30 seconds'))),
    '0.7.9', jsonb_build_array(3, 3, 5, to_jsonb(pg_temp.t('-3 days -2 hours')), to_jsonb(pg_temp.t('-5 minutes')))));
select pg_temp.check('version reach by platform',
  (select r->'by_platform' from r_versions, jsonb_array_elements(v->'reach') r where r->>'version' = '0.7.9'),
  '[{"platform": "Android Mobile", "installations_ever": 1, "installations_30d": 1},
    {"platform": "Android TV", "installations_ever": 1, "installations_30d": 1},
    {"platform": "Windows", "installations_ever": 1, "installations_30d": 1}]');
select pg_temp.check('daily adoption',
  (select jsonb_agg(d order by d->>'day', d->>'version') from r_versions, jsonb_array_elements(v->'daily') d
   where d->>'day' in ('2026-10-19', '2026-10-21')),
  '[{"day": "2026-10-19", "version": "0.7.10-beta.4", "installations": 1},
    {"day": "2026-10-19", "version": "0.7.9", "installations": 2},
    {"day": "2026-10-21", "version": "0.7.10-beta.4", "installations": 2},
    {"day": "2026-10-21", "version": "0.7.9", "installations": 1}]');

-- Live.
create temporary table r_live as select public.orvix_cc_live(pg_temp.now(), 200) as v;
select pg_temp.check('live counts', (select v->'counts' from r_live),
  '{"online": 2, "background": 1, "ended": 0, "lost": 1, "total": 4}');
select pg_temp.check('live order and joins',
  (select jsonb_agg(jsonb_build_array(right(s->>'session_id', 2), s->'state', s->'country', s->'device_model'))
   from r_live, jsonb_array_elements(v->'sessions') s),
  '[["01", "online", "LK", "MIBOX4"], ["04", "online", "DE", null],
    ["03", "lost", null, "SM-S928B"], ["09", "background", "LK", "MIBOX4"]]');
select pg_temp.check('live limit is reported',
  (select jsonb_build_array(v->'truncated', jsonb_array_length(v->'sessions'))
   from (select public.orvix_cc_live(pg_temp.now(), 1) as v) x),
  '[true, 1]');

-- Installations explorer.
create function pg_temp.total(p_filter jsonb) returns jsonb language sql
as $$ select public.orvix_cc_installations(pg_temp.now(), p_filter, 'last_seen', 50, 0)->'total' $$;
select pg_temp.check('explorer filters', jsonb_build_array(
    pg_temp.total('{}'),
    pg_temp.total('{"platform": "Android Mobile"}'),
    pg_temp.total('{"version": "0.7.9"}'),
    pg_temp.total('{"version": "unknown"}'),
    pg_temp.total('{"country": "unknown"}'),
    pg_temp.total(jsonb_build_object('account', pg_temp.id('U3'))),
    pg_temp.total(jsonb_build_object('account', pg_temp.id('U1'))),
    pg_temp.total('{"devices": [["samsung", "SM-S928B"], ["Xiaomi", "MIBOX4"]]}'),
    pg_temp.total('{"devices": [[null, null]]}'),  -- i3 i4 i6 i8
    pg_temp.total('{"active_days": 1}'),
    pg_temp.total('{"signed_in": true}'),
    pg_temp.total('{"search": "00000000-0000-4000-8000-00000000000"}'),
    pg_temp.total('{"search": "00000000-0000-4000-8000-000000000003"}'),
    pg_temp.total('{"platform": "Android Mobile", "active_days": 30}')),
  '[7, 2, 2, 1, 2, 1, 2, 2, 4, 4, 3, 7, 1, 1]');
select pg_temp.check('explorer sorting and paging', jsonb_build_array(
    (select jsonb_agg(right(r->>'installation_id', 1)) from jsonb_array_elements(
       public.orvix_cc_installations(pg_temp.now(), '{}', 'last_seen', 3, 0)->'rows') r),
    (select jsonb_agg(right(r->>'installation_id', 1)) from jsonb_array_elements(
       public.orvix_cc_installations(pg_temp.now(), '{}', 'last_seen', 3, 3)->'rows') r),
    (select jsonb_agg(right(r->>'installation_id', 1)) from jsonb_array_elements(
       public.orvix_cc_installations(pg_temp.now(), '{}', 'first_seen', 2, 0)->'rows') r)),
  '[["1", "6", "2"], ["8", "3", "4"], ["8", "6"]]');
select pg_temp.check('explorer row', (
    select r - 'first_seen_at' - 'last_seen_at' from jsonb_array_elements(
      public.orvix_cc_installations(pg_temp.now(), '{"platform": "Windows"}', null, 50, 0)->'rows') r),
  jsonb_build_object('installation_id', pg_temp.id('i3'), 'user_id', pg_temp.id('U1'), 'country', 'US',
    'platform', 'Windows', 'platform_raw', 'Windows', 'app_version', 'v0.7.9+4210', 'build_number', '4210',
    'os_version', '"Windows 11 Pro" 10.0 (Build 22631)', 'locale', 'en-US', 'is_tv', false,
    'device_manufacturer', null, 'device_model', null, 'device_type', 'Desktop', 'sessions_total', 2));
do $$
begin
  perform public.orvix_cc_installations(pg_temp.now(), '{}', 'drop table', 10, 0);
  raise exception 'unknown sort accepted';
exception when invalid_parameter_value then null;
end;
$$;

-- Installation detail.
create temporary table r_inst as
  select public.orvix_cc_installation(pg_temp.now(), pg_temp.id('i1')) as v;
select pg_temp.check('installation totals', (select v->'totals' from r_inst),
  '{"sessions": 3, "events": 2, "errors": 1}');
select pg_temp.check('installation versions',
  (select jsonb_agg(jsonb_build_array(x->'version', x->'sessions')) from r_inst, jsonb_array_elements(v->'versions') x),
  '[["0.7.10-beta.4", 2], ["0.7.9", 1]]');
select pg_temp.check('installation accounts',
  (select jsonb_agg(x->'currently_linked') from r_inst, jsonb_array_elements(v->'accounts') x), '[true]');
select pg_temp.check('installation session durations',
  (select jsonb_agg(x->'duration_seconds') from r_inst, jsonb_array_elements(v->'sessions') x), '[870, 600, 1800]');
select pg_temp.check('missing installation',
  public.orvix_cc_installation(pg_temp.now(), '00000000-0000-4000-8000-0000000000ff'), null);

-- Account links: (U1,i1), (U1,i3), (U2,i6), and (U3,i5), which is no longer linked.
create temporary table r_links as select public.orvix_cc_account_links(pg_temp.now()) as v;
select pg_temp.check('account links',
  (select jsonb_agg(jsonb_build_array(right(l->>'user_id', 1), right(l->>'installation_id', 1),
     l->'sessions', l->'sessions_30d', l->'currently_linked') order by l->>'user_id', l->>'installation_id')
   from r_links, jsonb_array_elements(v->'links') l),
  '[["1", "1", 3, 3, true], ["1", "3", 1, 1, true], ["2", "6", 2, 2, true], ["3", "5", 1, 0, false]]');
select pg_temp.check('account link totals', (select jsonb_build_array(v->'total_links', v->'truncated') from r_links),
  '[4, false]');

-- Events.
select pg_temp.check('events', public.orvix_cc_events(pg_temp.now(), 30),
  '{"window_days": 30, "events": 4, "by_name": [
     {"event_name": "app_resumed", "category": "app", "events": 3, "installations": 2},
     {"event_name": "auth_signed_in", "category": "account", "events": 1, "installations": 1}]}');

-- Errors.
create temporary table r_errors as select public.orvix_cc_errors(pg_temp.now(), 30, '{}', 100) as v;
select pg_temp.check('error totals', (select v->'totals' from r_errors),
  '{"errors": 3, "fatal": 1, "installations": 3, "groups": 2}');
select pg_temp.check('error groups',
  (select jsonb_agg(g - 'fingerprint' - 'last_seen_at') from r_errors, jsonb_array_elements(v->'groups') g),
  jsonb_build_array(
    jsonb_build_object('error_type', 'PlatformException', 'sample_message', 'Playback failed for id 123',
      'errors', 2, 'fatal', 0, 'installations', 2, 'platforms', '["Android Mobile", "Android TV"]'::jsonb,
      'versions', '["0.7.10-beta.4", "0.7.9"]'::jsonb, 'first_seen_at', pg_temp.t('-40 days'),
      'errors_all_time', 3),
    jsonb_build_object('error_type', 'StateError', 'sample_message', 'Bad state: x',
      'errors', 1, 'fatal', 1, 'installations', 1, 'platforms', '["macOS"]'::jsonb,
      'versions', '["0.7.10-beta.4"]'::jsonb, 'first_seen_at', pg_temp.t('-10 minutes'),
      'errors_all_time', 1)));
select pg_temp.check('error filters', jsonb_build_array(
    public.orvix_cc_errors(pg_temp.now(), 30, '{"fatal": true}', 100)->'totals'->'errors',
    public.orvix_cc_errors(pg_temp.now(), 30, '{"platform": "Android TV"}', 100)->'totals'->'errors',
    public.orvix_cc_errors(pg_temp.now(), 30, '{"version": "0.7.9"}', 100)->'totals'->'errors',
    public.orvix_cc_errors(pg_temp.now(), 30,
      jsonb_build_object('fingerprint', public.orvix_cc_error_fingerprint('PlatformException', 'Playback failed for id 1')),
      100)->'totals'->'errors',
    public.orvix_cc_errors(pg_temp.now(), 1, '{}', 100)->'totals'->'errors',
    jsonb_array_length(public.orvix_cc_errors(pg_temp.now(), 7, '{}', 100)->'daily')),
  '[1, 1, 1, 2, 2, 7]');
select pg_temp.check('recent errors newest first, no stack',
  (select jsonb_agg(jsonb_build_array(r->'error_type', r->'has_stack', r ? 'stack')) from r_errors, jsonb_array_elements(v->'recent') r),
  '[["StateError", true, false], ["PlatformException", false, false], ["PlatformException", true, false]]');
select pg_temp.check('error detail carries the stack',
  (select public.orvix_cc_error(pg_temp.now(), id)->'stack' from public.orvix_analytics_errors where error_type = 'StateError'),
  '"at main.dart:1"');

-- Health. The future-dated heartbeat (s8, +1 hour) is counted in
-- future_rows but is not the latest heartbeat; s1's is (-30 seconds).
select pg_temp.check('health: latest ignores future rows',
  (select v->'latest'->'session_heartbeat_at' from (select public.orvix_cc_health(pg_temp.now()) as v) x),
  to_jsonb(pg_temp.t('-30 seconds')));
select pg_temp.check('health',
  (select jsonb_build_array(v->'contract', v->'future_rows', v->'latest'->'error_at')
   from (select public.orvix_cc_health(pg_temp.now()) as v) x),
  jsonb_build_array(1, '{"installations": 0, "sessions": 1}'::jsonb, to_jsonb(pg_temp.t('-10 minutes'))));

-- Access: only service_role can call the functions.
do $$
declare
  v_function regprocedure;
  v_count integer := 0;
begin
  for v_function in
    select p.oid::regprocedure from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%'
  loop
    v_count := v_count + 1;
    if has_function_privilege('anon', v_function, 'execute')
       or has_function_privilege('authenticated', v_function, 'execute') then
      raise exception '% is callable by a client role', v_function;
    end if;
    if not has_function_privilege('service_role', v_function, 'execute') then
      raise exception '% is not callable by service_role', v_function;
    end if;
  end loop;
  if v_count <> 16 then
    raise exception 'expected 16 Control Center functions, found %', v_count;
  end if;
end;
$$;

-- The functions read the tables with the caller's rights; service_role works.
set local role service_role;
select pg_temp.check('service_role call', public.orvix_cc_activity(timestamptz '2026-10-21 12:00:00+00')->'installations_total', '7');
reset role;

select 'control center checks passed';
