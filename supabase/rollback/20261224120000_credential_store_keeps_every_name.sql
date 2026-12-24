-- Undoes supabase/migrations/20261224120000_credential_store_keeps_every_name.sql
-- on the production project: the earlier load and save functions serve the app
-- again, with what users saved in the meantime written back through them.
--
-- The earlier store keeps what it always kept. AI Sinhala keys it does not
-- know stay on the devices that have them.
--
-- Run it in one transaction: the SQL editor does, psql needs --single-transaction.
-- It does not touch public.orvix_credential_sets or the Vault key; the last
-- lines of this file say how to remove them later.

do $$
declare
  v_user uuid;
  v_set jsonb;
  v_type text;
  v_path text := current_setting('search_path');
begin
  if to_regproc('orvix_private.earlier_load_orvix_credentials') is null
     or to_regproc('orvix_private.earlier_save_orvix_credentials') is null then
    raise exception 'There is no earlier credential store to go back to. Nothing was changed.';
  end if;
  select format_type(p.proargtypes[0], null) into v_type from pg_proc p
  where p.oid = to_regproc('orvix_private.earlier_save_orvix_credentials');

  -- As each user, with the search path of the Data API.
  perform set_config('search_path', 'public, extensions', true);
  for v_user in select c.user_id from public.orvix_credential_sets c loop
    perform set_config('request.jwt.claim.sub', v_user::text, true),
            set_config('request.jwt.claims',
              json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    v_set := orvix_private.read_credential_set();
    begin
      execute format('select orvix_private.earlier_save_orvix_credentials($1::%s)', v_type)
        using v_set::text;
    exception when others then
      -- It refuses names it does not know: only those it was made for.
      select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) into v_set
      from jsonb_each(v_set) e
      where e.key in ('orvix_torbox_api_token_v1', 'pikpak_access_token',
        'pikpak_refresh_token', 'pikpak_username', 'pikpak_user_id');
      execute format('select orvix_private.earlier_save_orvix_credentials($1::%s)', v_type)
        using v_set::text;
    end;
  end loop;
  perform set_config('search_path', v_path, true),
          set_config('request.jwt.claim.sub', '', true),
          set_config('request.jwt.claims', '', true);
end;
$$;

drop function public.load_orvix_credentials();
drop function public.save_orvix_credentials(jsonb);

do $$
declare
  v_name text;
  v_function regprocedure;
begin
  foreach v_name in array array['load_orvix_credentials', 'save_orvix_credentials'] loop
    v_function := to_regproc('orvix_private.earlier_' || v_name)::oid::regprocedure;
    execute format('alter function %s rename to %I', v_function, v_name);
    execute format('alter function %s set schema public', v_function);
  end loop;
end;
$$;

notify pgrst, 'reload schema';

-- Later, once nothing needs the new store any more:
--   truncate public.orvix_credential_sets;
--   delete from vault.secrets where name = 'orvix_credential_key';
