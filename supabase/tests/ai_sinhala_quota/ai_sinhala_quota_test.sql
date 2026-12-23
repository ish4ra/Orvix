-- Checks the daily quota of Orvix Managed AI Sinhala. Run with run.sh. The
-- calls are the ones supabase/functions/translate-subtitle-si/production.ts
-- makes, with the same argument names and as the same role.
\set ON_ERROR_STOP on

select set_config('test.a', '00000000-0000-4000-8000-00000000000a', false) \gset ignored_
select set_config('test.b', '00000000-0000-4000-8000-00000000000b', false) \gset ignored_

insert into auth.users (id, email) values
  (current_setting('test.a')::uuid, 'a@example.test'),
  (current_setting('test.b')::uuid, 'b@example.test');

-- The reply as the function reads it: `{"allowed": ..., "used": ...}`.
create function pg_temp.consume(p_user text, p_day date, p_cues integer, p_limit integer default 100)
returns text
language sql as $$
  select format('%s %s', to_jsonb(q) -> 'allowed', to_jsonb(q) -> 'used')
  from public.orvix_ai_si_v2_consume_quota(
    p_user_id => current_setting('test.' || p_user)::uuid,
    p_day => p_day, p_cues => p_cues, p_limit => p_limit) q
$$;
create function pg_temp.release(p_user text, p_day date, p_cues integer)
returns void
language sql as $$
  select public.orvix_ai_si_v2_release_quota(
    p_user_id => current_setting('test.' || p_user)::uuid,
    p_day => p_day, p_cues => p_cues)
$$;

set role service_role;
do $$
declare
  v_day constant date := '2026-12-12';
begin
  -- Test Connection: reads, charges nothing.
  assert pg_temp.consume('a', v_day, 0) = 'true 0', 'reading a new day';

  assert pg_temp.consume('a', v_day, 40) = 'true 40', 'first batch';
  assert pg_temp.consume('a', v_day, 40) = 'true 80', 'second batch';
  assert pg_temp.consume('a', v_day, 21) = 'false 80', 'a batch that does not fit is not charged';
  assert pg_temp.consume('a', v_day, 20) = 'true 100', 'the last line of the day';
  assert pg_temp.consume('a', v_day, 1) = 'false 100', 'nothing is left';
  assert pg_temp.consume('a', v_day, 0) = 'true 100', 'reading a used-up day';

  -- A batch that produced nothing is given back.
  perform pg_temp.release('a', v_day, 20);
  assert pg_temp.consume('a', v_day, 0) = 'true 80', 'released';
  perform pg_temp.release('a', v_day, 500);
  assert pg_temp.consume('a', v_day, 0) = 'true 0', 'never below zero';
  perform pg_temp.release('a', v_day, -50);
  assert pg_temp.consume('a', v_day, 0) = 'true 0', 'a release never charges';
  assert pg_temp.consume('a', v_day, -50) = 'false 0', 'a charge never releases';

  -- Every day and every user has a count of its own.
  assert pg_temp.consume('a', v_day, 100) = 'true 100', 'used up again';
  assert pg_temp.consume('a', v_day + 1, 100) = 'true 100', 'the next day starts at zero';
  assert pg_temp.consume('b', v_day, 100) = 'true 100', 'another user starts at zero';
  perform pg_temp.release('b', v_day + 1, 5);
  assert pg_temp.consume('b', v_day + 1, 0) = 'true 0', 'releasing a day that was never used';
end;
$$;
reset role;

-- No client role can read the counts or call the functions.
do $$
declare
  v_role text;
  v_statement text;
begin
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_statement in array array[
      'select 1 from public.orvix_ai_si_v2_usage',
      'update public.orvix_ai_si_v2_usage set cues = 0',
      'select pg_temp.consume(''a'', ''2026-12-12'', 0)',
      'select pg_temp.release(''a'', ''2026-12-12'', 100)'
    ] loop
      execute format('set local role %I', v_role);
      begin
        execute v_statement;
        raise exception '% could run: %', v_role, v_statement;
      exception when insufficient_privilege then null;
      end;
      reset role;
    end loop;
  end loop;
end;
$$;

-- Deleting an account removes its counts and nobody else's, and a request
-- that is still running cannot bring them back.
delete from auth.users where id = current_setting('test.a')::uuid;
do $$
begin
  assert (select array_agg(distinct user_id) from public.orvix_ai_si_v2_usage)
    = array[current_setting('test.b')::uuid], 'counts of a deleted account';
  perform pg_temp.consume('a', '2026-12-12', 1);
  raise exception 'a deleted account was charged';
exception when foreign_key_violation then null;
end;
$$;

select 'AI Sinhala quota checks passed' as result;
