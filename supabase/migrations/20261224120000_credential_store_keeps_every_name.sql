-- Makes the Orvix account keep every credential the app saves.
--
-- load_orvix_credentials() and save_orvix_credentials(p_payload) were made by
-- hand in the production project on 30 September 2026, when the app stored
-- five names (TorBox and PikPak). Their source is in no migration. The app
-- has since added AI Sinhala keys and the AI provider under new names. A
-- store that keeps only the names it was made for loses those: a Gemini key
-- saved on the phone never reaches the TV.
--
-- The app keeps calling the same two functions with the same parameter, so
-- released versions need no update. Behind them, the whole set is now kept
-- as sent in public.orvix_credential_sets, encrypted with a key that only
-- Vault holds.
--
-- Nothing is lost on the way. The earlier functions move to the schema
-- orvix_private, which the Data API does not serve. Until a user's next save,
-- load answers with what the earlier store holds for them. That save brings
-- the whole set over and deletes the earlier copy, so a provider the user
-- disconnects is not left behind.
--
-- Run it in one transaction: the SQL editor does, psql needs --single-transaction.
-- Running it again is harmless. The way back is
-- supabase/rollback/20261224120000_credential_store_keeps_every_name.sql.

-- Stops before changing anything when the project is not as expected.
do $$
begin
  if to_regprocedure('extensions.pgp_sym_encrypt(text,text,text)') is null then
    raise exception 'pgcrypto is not installed in the schema "extensions". Nothing was changed.';
  end if;
  if to_regclass('vault.decrypted_secrets') is null then
    create extension if not exists supabase_vault cascade;
  end if;
  if to_regclass('public.orvix_user_credentials') is not null and not exists (
    select 1 from pg_attribute a
    where a.attrelid = to_regclass('public.orvix_user_credentials')
      and a.attname = 'user_id' and not a.attisdropped
  ) then
    raise exception 'public.orvix_user_credentials has no user_id column. Nothing was changed.';
  end if;
end;
$$;

create schema if not exists orvix_private;
revoke all on schema orvix_private from public, anon, service_role;
grant usage on schema orvix_private to authenticated;

-- One encrypted credential set per user. Only the functions below reach it.
create table if not exists public.orvix_credential_sets (
  user_id uuid primary key references auth.users (id) on delete cascade,
  payload bytea not null,
  updated_at timestamptz not null default now()
);
alter table public.orvix_credential_sets enable row level security;
revoke all on table public.orvix_credential_sets from anon, authenticated, service_role;
-- For delete_orvix_account_data, which runs as the service role.
grant select, delete on table public.orvix_credential_sets to service_role;

do $$
begin
  if not exists (select 1 from vault.secrets s where s.name = 'orvix_credential_key') then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'orvix_credential_key',
      'Encrypts public.orvix_credential_sets. Deleting it makes every saved '
      'provider connection and AI key unreadable.');
  end if;
end;
$$;

-- The user id is part of the passphrase, so a payload copied to another
-- user's row cannot be read there. Fails rather than reporting an empty set:
-- the app would take that for credentials removed by another device.
create or replace function orvix_private.credential_passphrase(p_user_id uuid)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_key text;
begin
  select s.decrypted_secret into v_key
  from vault.decrypted_secrets s where s.name = 'orvix_credential_key';
  if coalesce(v_key, '') = '' or p_user_id is null then
    raise exception 'The credential key is not available';
  end if;
  return v_key || ':' || p_user_id::text;
end;
$$;

-- The signed-in user's set, or null when nothing was saved here yet.
create or replace function orvix_private.read_credential_set()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_payload bytea;
begin
  select c.payload into v_payload
  from public.orvix_credential_sets c where c.user_id = auth.uid();
  if v_payload is null then
    return null;
  end if;
  return extensions.pgp_sym_decrypt(
    v_payload, orvix_private.credential_passphrase(auth.uid()))::jsonb;
end;
$$;

-- The JSON object in whatever shape the earlier load function returns: an
-- object, JSON text, one row, or a row that holds the object in one column.
-- The app reads the same shapes (parseCredentialPayload).
create or replace function orvix_private.credential_object(p_value jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_value jsonb := p_value;
  v_names text[];
begin
  for i in 1..5 loop
    case jsonb_typeof(v_value)
      when 'string' then
        begin
          v_value := (v_value #>> '{}')::jsonb;
        exception when others then
          return '{}'::jsonb;
        end;
      when 'array' then
        if jsonb_array_length(v_value) <> 1 then
          return '{}'::jsonb;
        end if;
        v_value := v_value -> 0;
      when 'object' then
        v_names := array(select jsonb_object_keys(v_value));
        if cardinality(v_names) <> 1 or v_names[1] not in
            ('payload', 'credentials', 'load_orvix_credentials') then
          return v_value;
        end if;
        v_value := v_value -> v_names[1];
      else
        return '{}'::jsonb;
    end case;
  end loop;
  return '{}'::jsonb;
end;
$$;

revoke all on all functions in schema orvix_private from public, anon, service_role;
revoke all on function orvix_private.credential_passphrase(uuid) from authenticated;
grant execute on function
  orvix_private.read_credential_set(),
  orvix_private.credential_object(jsonb)
  to authenticated;

-- Moves the earlier functions out of the API, once. A function that already
-- uses the new store is this migration's own and is replaced below.
do $$
declare
  v_name text;
  v_function regprocedure;
begin
  foreach v_name in array array['load_orvix_credentials', 'save_orvix_credentials'] loop
    for v_function in
      select p.oid::regprocedure from pg_proc p
      where p.pronamespace = 'public'::regnamespace
        and p.proname = v_name
        and p.prosrc not like '%orvix_credential_sets%'
        and p.prosrc not like '%read_credential_set%'
    loop
      execute format('alter function %s set schema orvix_private', v_function);
      execute format('alter function orvix_private.%I(%s) rename to %I', v_name,
        pg_get_function_identity_arguments(v_function), 'earlier_' || v_name);
    end loop;
  end loop;
end;
$$;

-- Runs with the caller's rights: an earlier function that relies on row level
-- security must not run as the owner, who sees every row. It also gets the
-- search path the Data API gave it.
create or replace function public.load_orvix_credentials()
returns jsonb
language plpgsql
security invoker
set search_path = public, extensions
as $$
declare
  v_set jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  v_set := orvix_private.read_credential_set();
  if v_set is null and to_regproc('orvix_private.earlier_load_orvix_credentials') is not null then
    execute 'select jsonb_agg(to_jsonb(c)) from orvix_private.earlier_load_orvix_credentials() c'
      into v_set;
    v_set := orvix_private.credential_object(v_set);
  end if;
  return coalesce(v_set, '{}'::jsonb);
end;
$$;

-- p_payload is the complete set: a name left out is removed, {} clears it.
create or replace function public.save_orvix_credentials(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if jsonb_typeof(p_payload) is distinct from 'object' then
    raise exception 'The credentials must be a JSON object' using errcode = '22023';
  end if;
  if octet_length(p_payload::text) > 65536 then
    raise exception 'The credentials are too large' using errcode = '22023';
  end if;

  insert into public.orvix_credential_sets as c (user_id, payload)
  values (v_user, extensions.pgp_sym_encrypt(p_payload::text,
    orvix_private.credential_passphrase(v_user), 'cipher-algo=aes256'))
  on conflict (user_id) do update
    set payload = excluded.payload, updated_at = now();

  if to_regclass('public.orvix_user_credentials') is not null then
    execute 'delete from public.orvix_user_credentials where user_id::text = $1'
      using v_user::text;
  end if;
end;
$$;

revoke all on function public.load_orvix_credentials() from public, anon, service_role;
revoke all on function public.save_orvix_credentials(jsonb) from public, anon, service_role;
grant execute on function public.load_orvix_credentials() to authenticated;
grant execute on function public.save_orvix_credentials(jsonb) to authenticated;

-- As in 20261007120000_account_deletion.sql, plus the new table.
create or replace function public.delete_orvix_account_data(p_user_id uuid)
returns void
language plpgsql
security invoker
set search_path = public
as $$
begin
  if p_user_id is null then
    raise exception 'A user id is required';
  end if;

  delete from public.orvix_tv_login_sessions where approved_user_id = p_user_id;
  delete from public.orvix_user_state where user_id = p_user_id;
  delete from public.orvix_credential_sets where user_id = p_user_id;
  if to_regclass('public.orvix_user_credentials') is not null then
    -- Dynamic so the function also works where the table does not exist.
    execute 'delete from public.orvix_user_credentials where user_id = $1'
      using p_user_id;
  end if;
end;
$$;

revoke all on function public.delete_orvix_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_orvix_account_data(uuid)
  to service_role;

-- The Data API picks up the replaced functions at once.
notify pgrst, 'reload schema';
