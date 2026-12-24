-- Checks 20261224120000_credential_store_keeps_every_name.sql against users
-- who had credentials before it. Run by migration.sh.

create function pg_temp.load_as(p_user uuid) returns jsonb
language plpgsql as $$
declare
  v_set jsonb;
begin
  perform pg_temp.sign_in(p_user);
  set local role authenticated;
  v_set := public.load_orvix_credentials();
  reset role;
  perform pg_temp.sign_in(null);
  return v_set;
end;
$$;

create function pg_temp.save_as(p_user uuid, p_set jsonb) returns void
language plpgsql as $$
begin
  perform pg_temp.sign_in(p_user);
  set local role authenticated;
  perform public.save_orvix_credentials(p_set);
  reset role;
  perform pg_temp.sign_in(null);
end;
$$;

create function pg_temp.earlier_rows(p_user uuid) returns bigint
language plpgsql as $$
declare
  v_count bigint := 0;
begin
  if to_regclass('public.orvix_user_credentials') is not null then
    execute 'select count(*) from public.orvix_user_credentials where user_id = $1'
      into v_count using p_user;
  end if;
  return v_count;
end;
$$;

do $$
declare
  v_had_store boolean := to_regclass('public.orvix_user_credentials') is not null;
  v_a earlier_sets;
  v_b earlier_sets;
  v_set jsonb;
  v_key uuid;
  v_ai constant jsonb := json_build_object(
    'orvix_ai_gemini_api_key_v1', 'made-up-gemini-key',
    'orvix.ai_subtitles.v2.provider.gemini', 'made-up-v2-gemini-key',
    'orvix.ai_subtitles.v2.provider_choice', '{"provider":"gemini"}');
begin
  select * into v_a from earlier_sets where owner = 'a';
  select * into v_b from earlier_sets where owner = 'b';

  -- Nothing was lost, and each user gets their own set.
  assert pg_temp.load_as(v_a.user_id) = case when v_had_store then v_a.stored else '{}' end,
    format('user a''s earlier credentials: %s', pg_temp.load_as(v_a.user_id));
  assert pg_temp.load_as(v_b.user_id) = case when v_had_store then v_b.stored else '{}' end,
    'user b''s earlier credentials';

  -- The phone: loads the set, adds the AI entries, saves it whole. The TV
  -- then loads all of it.
  v_set := pg_temp.load_as(v_a.user_id) || v_ai;
  perform pg_temp.save_as(v_a.user_id, v_set);
  assert pg_temp.load_as(v_a.user_id) = v_set, 'the AI entries were not kept';
  assert v_set ->> 'orvix_ai_gemini_api_key_v1' = 'made-up-gemini-key', 'the Gemini key';

  -- The earlier copy went with that save, and only user a's.
  assert pg_temp.earlier_rows(v_a.user_id) = 0, 'an earlier copy of user a''s set remains';
  assert pg_temp.earlier_rows(v_b.user_id) = v_had_store::int, 'user b''s earlier copy changed';
  assert pg_temp.load_as(v_b.user_id) = case when v_had_store then v_b.stored else '{}' end,
    'user b''s set changed with user a''s save';

  -- A provider disconnected after the migration does not come back.
  perform pg_temp.save_as(v_b.user_id, '{}');
  assert pg_temp.load_as(v_b.user_id) = '{}', 'a cleared set came back';

  -- A payload in another user's row cannot be read there.
  perform pg_temp.save_as(v_b.user_id, '{"contract_torbox":"b"}');
  update public.orvix_credential_sets set payload =
    (select payload from public.orvix_credential_sets where user_id = v_a.user_id)
   where user_id = v_b.user_id;
  begin
    perform pg_temp.load_as(v_b.user_id);
    raise exception 'user b read user a''s payload';
  exception when external_routine_invocation_exception then null;
  end;
  perform pg_temp.save_as(v_b.user_id, '{"contract_torbox":"b"}');

  -- Without the key, load fails. An empty answer would tell every device
  -- that its credentials had been removed.
  select id into v_key from vault.secrets where name = 'orvix_credential_key';
  perform vault.update_secret(v_key, new_name => 'moved-away');
  begin
    perform pg_temp.load_as(v_a.user_id);
    raise exception 'load answered without the key';
  exception when raise_exception then
    if sqlerrm <> 'The credential key is not available' then raise; end if;
  end;
  perform vault.update_secret(v_key, new_name => 'orvix_credential_key');
  assert pg_temp.load_as(v_a.user_id) = v_set, 'user a''s set with the key back';

  -- Only a JSON object of a sane size is a credential set.
  begin
    perform pg_temp.save_as(v_a.user_id, '["x"]');
    raise exception 'an array was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform pg_temp.save_as(v_a.user_id, jsonb_build_object('x', repeat('x', 70000)));
    raise exception 'a very large set was accepted';
  exception when invalid_parameter_value then null;
  end;
end;
$$;

-- What a signed-in user can reach: the two functions, not what is behind them.
do $$
declare
  v_role text;
begin
  assert (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('load_orvix_credentials', 'save_orvix_credentials')) = 2,
    'more than the two functions are left in public';
  foreach v_role in array array['anon', 'authenticated', 'service_role'] loop
    assert not has_function_privilege(v_role,
      'orvix_private.credential_passphrase(uuid)', 'execute'), v_role || ' can read the key';
    assert has_schema_privilege(v_role, 'orvix_private', 'usage')
      = (v_role = 'authenticated'), v_role || ' on orvix_private';
  end loop;
  assert not has_table_privilege('authenticated', 'public.orvix_credential_sets', 'select'),
    'authenticated reads the table';
end;
$$;

-- Another run finds nothing left to move and keeps the key.
select id as key_before from vault.secrets where name = 'orvix_credential_key' \gset
\ir ../../migrations/20261224120000_credential_store_keeps_every_name.sql
do $$
declare
  v_a earlier_sets;
begin
  select * into v_a from earlier_sets where owner = 'a';
  assert pg_temp.load_as(v_a.user_id) ? 'orvix_ai_gemini_api_key_v1', 'the set after another run';
end;
$$;
select 1 / (count(*) = 1)::int as same_key from vault.secrets
 where name = 'orvix_credential_key' and id = :'key_before' \gset

select 'migration checks passed' as result;
