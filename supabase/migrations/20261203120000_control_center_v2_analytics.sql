-- Control Center V2: read-only analytics functions for the orvix-admin
-- Edge Function.
--
-- Why: V1 paged up to 50,000 raw rows into the Edge Function and counted
-- them there, which hit row caps (and reported "truncated"), took dozens of
-- sequential requests, and spread metric definitions across TypeScript.
-- These functions aggregate in the database instead, so every count is
-- exact and each definition lives in one place.
--
-- Contract:
--   * Read-only. No table, column, policy, grant on a table, or data change.
--   * Every function takes `p_now` (the request time chosen by the Edge
--     Function), so one request uses one clock, and tests are deterministic.
--   * Time windows are rolling intervals ending at p_now. Daily series use
--     UTC calendar days.
--   * Callable by service_role only. anon and authenticated cannot execute
--     them (supabase/tests/security checks this).
--   * Telemetry labels are normalized here once (platform, version key,
--     country); the Edge Function never re-derives them.
--
-- Rollback: `drop function` each function below. Nothing else depends on them.

-- ---------------------------------------------------------------------------
-- Normalization helpers
-- ---------------------------------------------------------------------------

-- The Orvix build that sent telemetry. Clients send exactly one of these
-- labels (OrvixTelemetryService / telemetryPlatformName); case, spacing and
-- punctuation are tolerated. Anything else, including a bare "android",
-- stays 'Unknown' and is never folded into a real platform.
create or replace function public.orvix_cc_platform(p_value text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case lower(regexp_replace(coalesce(p_value, ''), '[^A-Za-z]', '', 'g'))
    when 'androidmobile' then 'Android Mobile'
    when 'androidtv' then 'Android TV'
    when 'windows' then 'Windows'
    when 'macos' then 'macOS'
    when 'ios' then 'iOS'
    when 'linux' then 'Linux'
    else 'Unknown'
  end
$$;

-- App version as used in release tags: no leading "v", no "+BUILD".
-- Null when nothing usable was reported.
create or replace function public.orvix_cc_version_key(p_value text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select nullif(
    split_part(regexp_replace(btrim(coalesce(p_value, '')), '^[vV]', ''), '+', 1),
    '')
$$;

-- ISO country code, or null when unknown ("XX" is the CDN's unknown).
create or replace function public.orvix_cc_country(p_value text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select case when p_value ~ '^[A-Z]{2}$' and p_value <> 'XX' then p_value end
$$;

-- Groups errors that differ only in ids and numbers.
create or replace function public.orvix_cc_error_fingerprint(p_type text, p_message text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select left(md5(
    coalesce(p_type, '') || E'\n' ||
    left(
      regexp_replace(
        regexp_replace(
          regexp_replace(coalesce(p_message, ''),
            '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
            '<id>', 'g'),
          '0x[0-9a-fA-F]+', '<hex>', 'g'),
        '[0-9]+', '<n>', 'g'),
      200)
  ), 12)
$$;

-- When a session stopped counting as active: its last message, never
-- before its start, at most 24 hours after it, and never after p_now.
create or replace function public.orvix_cc_session_end(
  p_started timestamptz,
  p_last_heartbeat timestamptz,
  p_now timestamptz
)
returns timestamptz
language sql
immutable
parallel safe
set search_path = ''
as $$
  select least(
    greatest(p_started, coalesce(p_last_heartbeat, p_started)),
    p_started + interval '24 hours',
    p_now)
$$;

-- ---------------------------------------------------------------------------
-- Health: contract version, database clock, latest telemetry per table.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_health(p_now timestamptz)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'contract', 1,
    'db_now', now(),
    -- Newest row at or before now (plus the usual 2 minutes of skew): a
    -- future-dated row is counted in future_rows and must not make stopped
    -- telemetry look fresh.
    'latest', jsonb_build_object(
      'installation_seen_at', (select max(last_seen_at) from public.orvix_analytics_installations
                               where last_seen_at <= p_now + interval '2 minutes'),
      'session_heartbeat_at', (select max(last_heartbeat_at) from public.orvix_analytics_sessions
                               where last_heartbeat_at <= p_now + interval '2 minutes'),
      'event_at', (select max(occurred_at) from public.orvix_analytics_events
                   where occurred_at <= p_now + interval '2 minutes'),
      'error_at', (select max(occurred_at) from public.orvix_analytics_errors
                   where occurred_at <= p_now + interval '2 minutes')
    ),
    'future_rows', jsonb_build_object(
      'installations', (select count(*) from public.orvix_analytics_installations
                        where last_seen_at > p_now + interval '2 minutes'),
      'sessions', (select count(*) from public.orvix_analytics_sessions
                   where last_heartbeat_at > p_now + interval '2 minutes'
                      or started_at > p_now + interval '2 minutes')
    ),
    'approx_rows', (
      select jsonb_object_agg(c.relname, greatest(c.reltuples, 0)::bigint)
      from pg_catalog.pg_class c
      where c.relnamespace = 'public'::regnamespace
        and c.relname in ('orvix_analytics_installations', 'orvix_analytics_sessions',
                          'orvix_analytics_events', 'orvix_analytics_errors')
    )
  )
$$;

-- ---------------------------------------------------------------------------
-- Activity: headline counts, session statistics and the 30-day daily series.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_activity(p_now timestamptz)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with
  bounds as (
    select
      p_now - interval '5 minutes' as m5,
      p_now - interval '24 hours' as h24,
      p_now - interval '7 days' as d7,
      p_now - interval '30 days' as d30,
      -- First of the 30 UTC calendar days ending today (today is partial).
      (date_trunc('day', p_now at time zone 'UTC') - interval '29 days') at time zone 'UTC' as day0
  ),
  inst as (
    select
      count(*) as total,
      count(*) filter (where last_seen_at >= b.m5) as active_5m,
      count(*) filter (where last_seen_at >= b.h24) as active_24h,
      count(*) filter (where last_seen_at >= b.d7) as active_7d,
      count(*) filter (where last_seen_at >= b.d30) as active_30d,
      count(*) filter (where first_seen_at >= b.h24 and first_seen_at <= p_now) as new_24h,
      count(*) filter (where first_seen_at >= b.d7 and first_seen_at <= p_now) as new_7d,
      count(*) filter (where first_seen_at >= b.d30 and first_seen_at <= p_now) as new_30d
    from public.orvix_analytics_installations, bounds b
  ),
  online as (
    select count(*) as sessions, count(distinct installation_id) as installations
    from public.orvix_analytics_sessions
    where is_foreground and ended_at is null
      and last_heartbeat_at >= p_now - interval '180 seconds'
      and last_heartbeat_at <= p_now + interval '120 seconds'
  ),
  sess30 as (
    select s.*,
      extract(epoch from (
        least(greatest(coalesce(s.ended_at, s.last_heartbeat_at), s.started_at),
              s.started_at + interval '24 hours') - s.started_at))::float8 as seconds,
      (s.started_at > p_now + interval '120 seconds'
        or s.last_heartbeat_at > p_now + interval '120 seconds') as future
    from public.orvix_analytics_sessions s, bounds b
    where s.started_at >= b.d30
  ),
  stats as (
    select
      count(*) filter (where not future) as sessions,
      count(*) filter (where future) as future_timestamps,
      count(*) filter (where not future and ended_at is null
                       and last_heartbeat_at - started_at < interval '1 second') as single_message,
      count(*) filter (where not future and ended_at is not null) as ended_explicitly,
      round(avg(seconds) filter (where not future))::bigint as avg_seconds,
      round((percentile_cont(0.5) within group (order by seconds) filter (where not future))::numeric)::bigint as median_seconds,
      round((percentile_cont(0.9) within group (order by seconds) filter (where not future))::numeric)::bigint as p90_seconds,
      count(*) filter (where not future and seconds >= 86400) as capped_sessions
    from sess30
  ),
  days as (
    select d as day_start, d + interval '1 day' as day_end
    from bounds b, generate_series(b.day0, b.day0 + interval '29 days', interval '1 day') d
  ),
  -- Sessions that can touch the window: started up to 24 h before its first
  -- day (a session counts on every UTC day between its start and its
  -- effective end).
  candidates as (
    select s.installation_id, s.started_at,
      public.orvix_cc_session_end(s.started_at, s.last_heartbeat_at, p_now) as active_until
    from public.orvix_analytics_sessions s, bounds b
    where s.started_at >= b.day0 - interval '24 hours'
      and s.started_at <= p_now
  ),
  daily as (
    select
      d.day_start,
      (select count(distinct c.installation_id) from candidates c
        where c.started_at < d.day_end and c.active_until >= d.day_start) as active_installations,
      (select count(*) from candidates c
        where c.started_at >= d.day_start and c.started_at < d.day_end) as sessions_started,
      (select count(*) from public.orvix_analytics_installations i
        where i.first_seen_at >= d.day_start and i.first_seen_at < d.day_end) as new_installations,
      (select count(*) from public.orvix_analytics_errors e
        where e.occurred_at >= d.day_start and e.occurred_at < d.day_end) as errors
    from days d
  )
  select jsonb_build_object(
    'windows', jsonb_build_object(
      'now', p_now,
      'active_5m_from', b.m5, 'active_24h_from', b.h24,
      'active_7d_from', b.d7, 'active_30d_from', b.d30,
      'daily_first_day', to_char(b.day0 at time zone 'UTC', 'YYYY-MM-DD'),
      'daily_timezone', 'UTC'),
    'installations_total', inst.total,
    'active_5m', inst.active_5m,
    'active_24h', inst.active_24h,
    'active_7d', inst.active_7d,
    'active_30d', inst.active_30d,
    'new_installations_24h', inst.new_24h,
    'new_installations_7d', inst.new_7d,
    'new_installations_30d', inst.new_30d,
    'online_sessions', online.sessions,
    'online_installations', online.installations,
    'signed_in_accounts_30d', (
      select count(distinct user_id) from public.orvix_analytics_sessions
      where user_id is not null and last_heartbeat_at >= b.d30),
    'sessions_total', (select count(*) from public.orvix_analytics_sessions),
    'sessions_30d', stats.sessions,
    'errors_30d', (select count(*) from public.orvix_analytics_errors where occurred_at >= b.d30),
    'fatal_errors_30d', (select count(*) from public.orvix_analytics_errors
                         where occurred_at >= b.d30 and fatal),
    'session_stats', jsonb_build_object(
      'sessions', stats.sessions,
      'avg_seconds', stats.avg_seconds,
      'median_seconds', stats.median_seconds,
      'p90_seconds', stats.p90_seconds,
      'single_message_sessions', stats.single_message,
      'ended_explicitly', stats.ended_explicitly,
      'capped_sessions', stats.capped_sessions,
      'future_timestamps', stats.future_timestamps),
    'daily', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(day_start at time zone 'UTC', 'YYYY-MM-DD'),
        'active_installations', active_installations,
        'sessions_started', sessions_started,
        'new_installations', new_installations,
        'errors', errors) order by day_start), '[]'::jsonb)
      from daily)
  )
  from bounds b, inst, online, stats
$$;

-- ---------------------------------------------------------------------------
-- Population: installations active within p_days (null = all time), broken
-- down by their latest reported attributes.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_population(p_now timestamptz, p_days integer)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_days is not null and (p_days < 1 or p_days > 400) then
    raise exception 'p_days must be between 1 and 400' using errcode = '22023';
  end if;
  return (
    with pop as (
      select i.*,
        public.orvix_cc_platform(i.platform) as platform_n,
        public.orvix_cc_version_key(i.app_version) as version_n,
        public.orvix_cc_country(i.country_code) as country_n
      from public.orvix_analytics_installations i
      where p_days is null or i.last_seen_at >= p_now - make_interval(days => p_days)
    )
    select jsonb_build_object(
      'window_days', p_days,
      'from', case when p_days is null then null else p_now - make_interval(days => p_days) end,
      'installations', (select count(*) from pop),
      'signed_in_installations', (select count(*) from pop where user_id is not null),
      'by_platform', (
        select coalesce(jsonb_agg(jsonb_build_object('platform', platform_n, 'installations', n,
                 'tv_flag', tv) order by n desc, platform_n), '[]'::jsonb)
        from (select platform_n, count(*) n, count(*) filter (where is_tv) tv
              from pop group by platform_n) x),
      'by_country', (
        select coalesce(jsonb_agg(jsonb_build_object('country', country_n, 'installations', n)
                 order by n desc, country_n nulls last), '[]'::jsonb)
        from (select country_n, count(*) n from pop group by country_n) x),
      'by_version_platform', (
        select coalesce(jsonb_agg(jsonb_build_object('version', version_n, 'platform', platform_n,
                 'installations', n) order by version_n, platform_n), '[]'::jsonb)
        from (select version_n, platform_n, count(*) n from pop group by 1, 2) x),
      'by_device', (
        select coalesce(jsonb_agg(jsonb_build_object('platform', platform_n,
                 'manufacturer', device_manufacturer, 'model', device_model,
                 'device_type', device_type, 'installations', n)
                 order by n desc, platform_n, device_manufacturer, device_model), '[]'::jsonb)
        from (select platform_n, device_manufacturer, device_model, device_type, count(*) n
              from pop group by 1, 2, 3, 4) x),
      'by_locale', (
        select coalesce(jsonb_agg(jsonb_build_object('locale', locale, 'installations', n)
                 order by n desc, locale nulls last), '[]'::jsonb)
        from (select locale, count(*) n from pop group by locale) x),
      'quality', jsonb_build_object(
        'unknown_platform', (select count(*) from pop where platform_n = 'Unknown'),
        'unknown_platform_labels', (
          select coalesce(jsonb_agg(label order by label), '[]'::jsonb)
          from (select distinct left(coalesce(nullif(btrim(platform), ''), '(empty)'), 40) as label
                from pop where platform_n = 'Unknown' order by 1 limit 5) x),
        'unknown_country', (select count(*) from pop where country_n is null),
        'missing_version', (select count(*) from pop where version_n is null),
        'form_factor_mismatch', (
          select count(*) from pop
          where (platform_n = 'Android Mobile' and lower(btrim(coalesce(device_type, ''))) = 'tv')
             or (platform_n = 'Android TV' and lower(btrim(coalesce(device_type, ''))) = 'mobile')),
        'tv_flag_inconsistent', (
          select count(*) from pop
          where (platform_n = 'Android TV') <> is_tv and platform_n <> 'Unknown'),
        'android_without_model', (
          select count(*) from pop
          where platform_n in ('Android Mobile', 'Android TV') and nullif(btrim(device_model), '') is null),
        'future_last_seen', (select count(*) from pop where last_seen_at > p_now + interval '2 minutes')
      )
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Versions: all-time reach from sessions, and a daily adoption series.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_versions(p_now timestamptz)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with
  bounds as (
    select p_now - interval '30 days' as d30,
      (date_trunc('day', p_now at time zone 'UTC') - interval '29 days') at time zone 'UTC' as day0
  ),
  s as (
    select installation_id, started_at, last_heartbeat_at,
      public.orvix_cc_version_key(app_version) as version_n,
      public.orvix_cc_platform(platform) as platform_n
    from public.orvix_analytics_sessions
    where started_at <= p_now + interval '120 seconds'
  ),
  reach as (
    select version_n,
      count(distinct installation_id) as installations_ever,
      count(distinct installation_id) filter (where last_heartbeat_at >= b.d30) as installations_30d,
      count(*) as sessions_total,
      min(started_at) as first_seen_at,
      max(last_heartbeat_at) as last_seen_at
    from s, bounds b
    group by version_n
  ),
  reach_platform as (
    select version_n, platform_n, count(distinct installation_id) as installations_ever,
      count(distinct installation_id) filter (where last_heartbeat_at >= b.d30) as installations_30d
    from s, bounds b
    group by 1, 2
  ),
  days as (
    select d as day_start, d + interval '1 day' as day_end
    from bounds b, generate_series(b.day0, b.day0 + interval '29 days', interval '1 day') d
  ),
  candidates as (
    select s.installation_id, s.version_n, s.started_at,
      public.orvix_cc_session_end(s.started_at, s.last_heartbeat_at, p_now) as active_until
    from s, bounds b
    where s.started_at >= b.day0 - interval '24 hours' and s.started_at <= p_now
  ),
  daily as (
    select d.day_start, c.version_n, count(distinct c.installation_id) as installations
    from days d
    join candidates c on c.started_at < d.day_end and c.active_until >= d.day_start
    group by 1, 2
  )
  select jsonb_build_object(
    'reach', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'version', r.version_n,
        'installations_ever', r.installations_ever,
        'installations_30d', r.installations_30d,
        'sessions_total', r.sessions_total,
        'first_seen_at', r.first_seen_at,
        'last_seen_at', r.last_seen_at,
        'by_platform', (
          select coalesce(jsonb_agg(jsonb_build_object('platform', p.platform_n,
                   'installations_ever', p.installations_ever,
                   'installations_30d', p.installations_30d) order by p.platform_n), '[]'::jsonb)
          from reach_platform p where p.version_n is not distinct from r.version_n)
      ) order by r.version_n), '[]'::jsonb)
      from reach r),
    'daily', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', to_char(day_start at time zone 'UTC', 'YYYY-MM-DD'),
        'version', version_n, 'installations', installations)
        order by day_start, version_n), '[]'::jsonb)
      from daily),
    'daily_first_day', (select to_char(day0 at time zone 'UTC', 'YYYY-MM-DD') from bounds)
  )
$$;

-- ---------------------------------------------------------------------------
-- Live: sessions with a message in the last 30 minutes, with their state.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_live(p_now timestamptz, p_limit integer)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with recent as (
    select s.*,
      case
        when s.ended_at is not null then 'ended'
        when not s.is_foreground then 'background'
        when s.last_heartbeat_at >= p_now - interval '180 seconds'
             and s.last_heartbeat_at <= p_now + interval '120 seconds' then 'online'
        else 'lost'
      end as state
    from public.orvix_analytics_sessions s
    where s.last_heartbeat_at >= p_now - interval '30 minutes'
      and s.last_heartbeat_at <= p_now + interval '120 seconds'
  ),
  limited as (
    select * from recent
    order by (state = 'online') desc, last_heartbeat_at desc, session_id
    limit greatest(1, least(coalesce(p_limit, 200), 1000))
  )
  select jsonb_build_object(
    'window_from', p_now - interval '30 minutes',
    'counts', jsonb_build_object(
      'online', (select count(*) from recent where state = 'online'),
      'background', (select count(*) from recent where state = 'background'),
      'ended', (select count(*) from recent where state = 'ended'),
      'lost', (select count(*) from recent where state = 'lost'),
      'total', (select count(*) from recent)),
    'truncated', (select count(*) from recent) > (select count(*) from limited),
    'sessions', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'session_id', l.session_id,
        'installation_id', l.installation_id,
        'user_id', l.user_id,
        'state', l.state,
        'started_at', l.started_at,
        'last_heartbeat_at', l.last_heartbeat_at,
        'ended_at', l.ended_at,
        'platform', public.orvix_cc_platform(l.platform),
        'platform_raw', l.platform,
        'app_version', l.app_version,
        'build_number', l.build_number,
        'country', public.orvix_cc_country(coalesce(l.country_code, i.country_code)),
        'os_version', i.os_version,
        'locale', i.locale,
        'is_tv', coalesce(i.is_tv, false),
        'device_manufacturer', i.device_manufacturer,
        'device_model', i.device_model,
        'device_type', i.device_type
      ) order by (l.state = 'online') desc, l.last_heartbeat_at desc, l.session_id), '[]'::jsonb)
      from limited l
      left join public.orvix_analytics_installations i using (installation_id))
  )
$$;

-- ---------------------------------------------------------------------------
-- Installations explorer: filtered, sorted, paged.
--
-- p_filter keys (all optional): platform, version ('unknown' = none
-- reported), country ('unknown'), active_days, account (uuid; any
-- installation the account was ever signed in on), signed_in (bool:
-- currently linked to an account), devices ([[manufacturer, model], ...],
-- exact raw values), search (installation id prefix).
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_installations(
  p_now timestamptz,
  p_filter jsonb,
  p_sort text,
  p_limit integer,
  p_offset integer
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_filter jsonb := coalesce(p_filter, '{}'::jsonb);
  v_account uuid := nullif(v_filter->>'account', '')::uuid;
  v_days integer := nullif(v_filter->>'active_days', '')::integer;
  v_limit integer := greatest(1, least(coalesce(p_limit, 50), 200));
  v_offset integer := greatest(0, least(coalesce(p_offset, 0), 100000));
begin
  if v_days is not null and (v_days < 1 or v_days > 400) then
    raise exception 'active_days must be between 1 and 400' using errcode = '22023';
  end if;
  if coalesce(p_sort, 'last_seen') not in ('last_seen', 'first_seen') then
    raise exception 'unknown sort %', p_sort using errcode = '22023';
  end if;
  return (
    with matched as (
      select i.*,
        public.orvix_cc_platform(i.platform) as platform_n,
        public.orvix_cc_version_key(i.app_version) as version_n,
        public.orvix_cc_country(i.country_code) as country_n
      from public.orvix_analytics_installations i
      where (v_days is null or i.last_seen_at >= p_now - make_interval(days => v_days))
        and (v_filter->>'platform' is null
             or public.orvix_cc_platform(i.platform) = v_filter->>'platform')
        and (v_filter->>'version' is null
             or (v_filter->>'version' = 'unknown' and public.orvix_cc_version_key(i.app_version) is null)
             or public.orvix_cc_version_key(i.app_version) = v_filter->>'version')
        and (v_filter->>'country' is null
             or (v_filter->>'country' = 'unknown' and public.orvix_cc_country(i.country_code) is null)
             or public.orvix_cc_country(i.country_code) = v_filter->>'country')
        and (v_filter->'signed_in' is null or jsonb_typeof(v_filter->'signed_in') <> 'boolean'
             or (i.user_id is not null) = (v_filter->>'signed_in')::boolean)
        and (v_account is null or i.user_id = v_account or exists (
              select 1 from public.orvix_analytics_sessions s
              where s.installation_id = i.installation_id and s.user_id = v_account))
        and (jsonb_typeof(v_filter->'devices') is distinct from 'array' or exists (
              select 1 from jsonb_array_elements(v_filter->'devices') d
              where i.device_manufacturer is not distinct from (d->>0)
                and i.device_model is not distinct from (d->>1)))
        and (coalesce(v_filter->>'search', '') = ''
             or i.installation_id::text like lower(v_filter->>'search') || '%')
    ),
    page as (
      select * from matched
      order by
        case when coalesce(p_sort, 'last_seen') = 'last_seen' then last_seen_at end desc nulls last,
        case when p_sort = 'first_seen' then first_seen_at end desc nulls last,
        installation_id
      limit v_limit offset v_offset
    )
    select jsonb_build_object(
      'total', (select count(*) from matched),
      'limit', v_limit,
      'offset', v_offset,
      'rows', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'installation_id', p.installation_id,
          'user_id', p.user_id,
          'first_seen_at', p.first_seen_at,
          'last_seen_at', p.last_seen_at,
          'country', p.country_n,
          'platform', p.platform_n,
          'platform_raw', p.platform,
          'app_version', p.app_version,
          'build_number', p.build_number,
          'os_version', p.os_version,
          'locale', p.locale,
          'is_tv', p.is_tv,
          'device_manufacturer', p.device_manufacturer,
          'device_model', p.device_model,
          'device_type', p.device_type,
          'sessions_total', (select count(*) from public.orvix_analytics_sessions s
                             where s.installation_id = p.installation_id)
        ) order by
          case when coalesce(p_sort, 'last_seen') = 'last_seen' then p.last_seen_at end desc nulls last,
          case when p_sort = 'first_seen' then p.first_seen_at end desc nulls last,
          p.installation_id), '[]'::jsonb)
        from page p)
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- One installation with its sessions, version history, events and errors.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_installation(p_now timestamptz, p_installation_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select case when i.installation_id is null then null else jsonb_build_object(
    'installation', jsonb_build_object(
      'installation_id', i.installation_id,
      'user_id', i.user_id,
      'first_seen_at', i.first_seen_at,
      'last_seen_at', i.last_seen_at,
      'country', public.orvix_cc_country(i.country_code),
      'platform', public.orvix_cc_platform(i.platform),
      'platform_raw', i.platform,
      'app_version', i.app_version,
      'build_number', i.build_number,
      'os_version', i.os_version,
      'locale', i.locale,
      'is_tv', i.is_tv,
      'device_manufacturer', i.device_manufacturer,
      'device_model', i.device_model,
      'device_type', i.device_type),
    'totals', jsonb_build_object(
      'sessions', (select count(*) from public.orvix_analytics_sessions s where s.installation_id = i.installation_id),
      'events', (select count(*) from public.orvix_analytics_events e where e.installation_id = i.installation_id),
      'errors', (select count(*) from public.orvix_analytics_errors e where e.installation_id = i.installation_id)),
    'accounts', (
      select coalesce(jsonb_agg(jsonb_build_object('user_id', user_id, 'last_at', last_at,
               'currently_linked', user_id = i.user_id) order by last_at desc), '[]'::jsonb)
      from (select s.user_id, max(s.last_heartbeat_at) as last_at
            from public.orvix_analytics_sessions s
            where s.installation_id = i.installation_id and s.user_id is not null
            group by s.user_id) a),
    'versions', (
      select coalesce(jsonb_agg(jsonb_build_object('version', version_n, 'sessions', n,
               'first_seen_at', first_at, 'last_seen_at', last_at) order by first_at desc), '[]'::jsonb)
      from (select public.orvix_cc_version_key(s.app_version) as version_n, count(*) n,
                   min(s.started_at) first_at, max(s.last_heartbeat_at) last_at
            from public.orvix_analytics_sessions s
            where s.installation_id = i.installation_id group by 1) v),
    'sessions', (
      select coalesce(jsonb_agg(x order by (x->>'started_at')::timestamptz desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'session_id', s.session_id, 'user_id', s.user_id,
              'started_at', s.started_at, 'last_heartbeat_at', s.last_heartbeat_at,
              'ended_at', s.ended_at, 'is_foreground', s.is_foreground,
              'platform', public.orvix_cc_platform(s.platform), 'app_version', s.app_version,
              'build_number', s.build_number, 'country', public.orvix_cc_country(s.country_code),
              'duration_seconds', extract(epoch from (
                least(greatest(coalesce(s.ended_at, s.last_heartbeat_at), s.started_at),
                      s.started_at + interval '24 hours') - s.started_at))::bigint) x
            from public.orvix_analytics_sessions s
            where s.installation_id = i.installation_id
            order by s.started_at desc limit 100) q),
    'events', (
      select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb)
      from (select jsonb_build_object('id', e.id, 'session_id', e.session_id, 'event_name', e.event_name,
              'event_category', e.event_category, 'properties', e.properties,
              'occurred_at', e.occurred_at) x
            from public.orvix_analytics_events e
            where e.installation_id = i.installation_id
            order by e.id desc limit 100) q),
    'errors', (
      select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb)
      from (select jsonb_build_object('id', e.id, 'session_id', e.session_id, 'error_type', e.error_type,
              'message', e.message, 'fatal', e.fatal, 'platform', public.orvix_cc_platform(e.platform),
              'app_version', e.app_version, 'occurred_at', e.occurred_at,
              'fingerprint', public.orvix_cc_error_fingerprint(e.error_type, e.message)) x
            from public.orvix_analytics_errors e
            where e.installation_id = i.installation_id
            order by e.id desc limit 50) q)
  ) end
  from (select 1) one
  left join public.orvix_analytics_installations i on i.installation_id = p_installation_id
$$;

-- ---------------------------------------------------------------------------
-- Accounts: every (account, installation) pair ever seen, from sessions and
-- the installation's current link. Names and emails come from Supabase Auth
-- in the Edge Function, not from here.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_account_links(p_now timestamptz)
returns jsonb
language sql
stable
set search_path = ''
as $$
  with links as (
    select user_id, installation_id, max(last_heartbeat_at) as last_at, min(started_at) as first_at,
      count(*) as sessions,
      count(*) filter (where started_at >= p_now - interval '30 days') as sessions_30d
    from public.orvix_analytics_sessions
    where user_id is not null
    group by 1, 2
    union all
    select user_id, installation_id, last_seen_at, first_seen_at, 0, 0
    from public.orvix_analytics_installations
    where user_id is not null
  ),
  merged as (
    select user_id, installation_id, max(last_at) as last_at, min(first_at) as first_at,
      sum(sessions)::bigint as sessions, sum(sessions_30d)::bigint as sessions_30d
    from links group by 1, 2
  ),
  capped as (
    select * from merged order by last_at desc, user_id, installation_id limit 5000
  )
  select jsonb_build_object(
    'total_links', (select count(*) from merged),
    'truncated', (select count(*) from merged) > 5000,
    'links', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', m.user_id,
        'installation_id', m.installation_id,
        'signed_in_last_at', m.last_at,
        'signed_in_first_at', m.first_at,
        'sessions', m.sessions,
        'sessions_30d', m.sessions_30d,
        'currently_linked', i.user_id is not distinct from m.user_id,
        'installation_last_seen_at', i.last_seen_at,
        'country', public.orvix_cc_country(i.country_code),
        'platform', public.orvix_cc_platform(i.platform),
        'app_version', i.app_version,
        'os_version', i.os_version,
        'is_tv', i.is_tv,
        'device_manufacturer', i.device_manufacturer,
        'device_model', i.device_model,
        'device_type', i.device_type
      ) order by m.last_at desc, m.user_id, m.installation_id), '[]'::jsonb)
      from capped m
      left join public.orvix_analytics_installations i using (installation_id))
  )
$$;

-- ---------------------------------------------------------------------------
-- Events: counts and distinct installations per event name in the window.
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_events(p_now timestamptz, p_days integer)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_days is null or p_days < 1 or p_days > 400 then
    raise exception 'p_days must be between 1 and 400' using errcode = '22023';
  end if;
  return (
    with e as (
      select * from public.orvix_analytics_events
      where occurred_at >= p_now - make_interval(days => p_days)
    )
    select jsonb_build_object(
      'window_days', p_days,
      'events', (select count(*) from e),
      'by_name', (
        select coalesce(jsonb_agg(jsonb_build_object('event_name', event_name, 'category', category,
                 'events', n, 'installations', inst) order by n desc, event_name), '[]'::jsonb)
        from (select event_name, min(event_category) as category, count(*) n,
                     count(distinct installation_id) inst
              from e group by event_name) x)
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Errors: grouped issues, daily counts and a filtered recent list.
--
-- p_filter keys (all optional): platform, version, fingerprint, fatal (bool).
-- ---------------------------------------------------------------------------
create or replace function public.orvix_cc_errors(
  p_now timestamptz,
  p_days integer,
  p_filter jsonb,
  p_limit integer
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_filter jsonb := coalesce(p_filter, '{}'::jsonb);
  v_limit integer := greatest(1, least(coalesce(p_limit, 100), 200));
begin
  if p_days is null or p_days < 1 or p_days > 90 then
    raise exception 'p_days must be between 1 and 90' using errcode = '22023';
  end if;
  return (
    with
    bounds as (
      select p_now - make_interval(days => p_days) as since,
        (date_trunc('day', p_now at time zone 'UTC') - make_interval(days => p_days - 1)) at time zone 'UTC' as day0
    ),
    all_errors as (
      select e.*,
        public.orvix_cc_error_fingerprint(e.error_type, e.message) as fingerprint,
        public.orvix_cc_platform(e.platform) as platform_n,
        public.orvix_cc_version_key(e.app_version) as version_n
      from public.orvix_analytics_errors e
    ),
    first_seen as (
      select fingerprint, min(occurred_at) as first_seen_at, count(*) as total_all_time
      from all_errors group by fingerprint
    ),
    w as (
      select a.* from all_errors a, bounds b
      where a.occurred_at >= b.since
        and (v_filter->>'platform' is null or a.platform_n = v_filter->>'platform')
        and (v_filter->>'version' is null
             or (v_filter->>'version' = 'unknown' and a.version_n is null)
             or a.version_n = v_filter->>'version')
        and (v_filter->>'fingerprint' is null or a.fingerprint = v_filter->>'fingerprint')
        and (jsonb_typeof(v_filter->'fatal') is distinct from 'boolean'
             or a.fatal = (v_filter->>'fatal')::boolean)
    ),
    groups as (
      select w.fingerprint,
        count(*) as errors,
        count(*) filter (where w.fatal) as fatal,
        count(distinct w.installation_id) as installations,
        max(w.occurred_at) as last_seen_at,
        array_agg(distinct w.platform_n order by w.platform_n) as platforms,
        array_agg(distinct coalesce(w.version_n, 'unknown')) as versions,
        (array_agg(w.error_type order by w.occurred_at desc, w.id desc))[1] as error_type,
        (array_agg(w.message order by w.occurred_at desc, w.id desc))[1] as sample_message
      from w group by w.fingerprint
    ),
    days as (
      select d as day_start, d + interval '1 day' as day_end
      from bounds b, generate_series(b.day0, b.day0 + make_interval(days => p_days - 1), interval '1 day') d
    )
    select jsonb_build_object(
      'window_days', p_days,
      'since', (select since from bounds),
      'totals', jsonb_build_object(
        'errors', (select count(*) from w),
        'fatal', (select count(*) from w where fatal),
        'installations', (select count(distinct installation_id) from w),
        'groups', (select count(*) from groups)),
      'groups', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'fingerprint', g.fingerprint, 'error_type', g.error_type, 'sample_message', g.sample_message,
          'errors', g.errors, 'fatal', g.fatal, 'installations', g.installations,
          'platforms', to_jsonb(g.platforms), 'versions', to_jsonb(g.versions),
          'first_seen_at', f.first_seen_at, 'last_seen_at', g.last_seen_at,
          'errors_all_time', f.total_all_time
        ) order by g.installations desc, g.errors desc, g.last_seen_at desc), '[]'::jsonb)
        from (select * from groups order by installations desc, errors desc, last_seen_at desc limit 100) g
        join first_seen f using (fingerprint)),
      'groups_truncated', (select count(*) from groups) > 100,
      'daily', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'day', to_char(d.day_start at time zone 'UTC', 'YYYY-MM-DD'),
          'errors', (select count(*) from w where w.occurred_at >= d.day_start and w.occurred_at < d.day_end),
          'fatal', (select count(*) from w where w.fatal and w.occurred_at >= d.day_start and w.occurred_at < d.day_end))
          order by d.day_start), '[]'::jsonb)
        from days d),
      'recent', (
        select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb)
        from (select jsonb_build_object('id', w.id, 'occurred_at', w.occurred_at,
                'error_type', w.error_type, 'message', w.message, 'fatal', w.fatal,
                'platform', w.platform_n, 'app_version', w.app_version,
                'installation_id', w.installation_id, 'session_id', w.session_id,
                'fingerprint', w.fingerprint, 'has_stack', w.stack is not null) x
              from w order by w.id desc limit v_limit) q)
    )
  );
end;
$$;

-- One error with its (redacted) stack trace. p_now is unused; it keeps the
-- calling convention uniform.
create or replace function public.orvix_cc_error(p_now timestamptz, p_id bigint)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object('id', e.id, 'occurred_at', e.occurred_at, 'error_type', e.error_type,
    'message', e.message, 'stack', e.stack, 'fatal', e.fatal,
    'platform', public.orvix_cc_platform(e.platform), 'app_version', e.app_version,
    'installation_id', e.installation_id, 'session_id', e.session_id, 'user_id', e.user_id,
    'fingerprint', public.orvix_cc_error_fingerprint(e.error_type, e.message))
  from public.orvix_analytics_errors e
  where e.id = p_id
$$;

-- ---------------------------------------------------------------------------
-- Grants: service_role only.
-- ---------------------------------------------------------------------------
do $$
declare
  v_function regprocedure;
begin
  for v_function in
    select p.oid::regprocedure from pg_catalog.pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname like 'orvix\_cc\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_function);
    execute format('grant execute on function %s to service_role', v_function);
  end loop;
end;
$$;
