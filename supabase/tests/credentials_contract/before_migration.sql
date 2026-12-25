-- What two users have in the earlier store before the migration. Run by
-- migration.sh, which also runs migration_test.sql afterwards.
create temporary table earlier_sets (owner text, user_id uuid, stored jsonb) on commit drop;

create function pg_temp.sign_in(p_user uuid) returns void
language sql as $$
  select set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true),
         set_config('request.jwt.claims', coalesce(json_build_object(
           'sub', p_user, 'role', 'authenticated')::text, ''), true);
$$;

do $$
declare
  v_owner text;
  v_user uuid;
  v_set jsonb;
begin
  foreach v_owner in array array['a', 'b'] loop
    v_user := gen_random_uuid();
    v_set := json_build_object('contract_torbox', 'earlier-' || v_owner,
                               'contract_pikpak', 'earlier-pikpak-' || v_owner);
    insert into auth.users (id, email)
    values (v_user, v_owner || '-earlier@example.invalid');
    insert into earlier_sets values (v_owner, v_user, v_set);
    if to_regproc('public.save_orvix_credentials') is not null then
      perform pg_temp.sign_in(v_user);
      set local role authenticated;
      set local search_path = public, extensions;
      execute format('select public.save_orvix_credentials(%L)', v_set);
      reset search_path;
      reset role;
    end if;
  end loop;
  perform pg_temp.sign_in(null);
end;
$$;
