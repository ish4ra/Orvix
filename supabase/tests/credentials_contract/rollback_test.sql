-- Checks supabase/rollback/20261224120000_credential_store_keeps_every_name.sql
-- after migration_test.sql. Run by migration.sh.
do $$
declare
  v_a earlier_sets;
  v_b earlier_sets;
  v_raw text;
  v_set jsonb;
begin
  select * into v_a from earlier_sets where owner = 'a';
  select * into v_b from earlier_sets where owner = 'b';
  assert to_regproc('orvix_private.earlier_load_orvix_credentials') is null, 'load is still moved';
  assert to_regproc('orvix_private.earlier_save_orvix_credentials') is null, 'save is still moved';

  perform pg_temp.sign_in(v_a.user_id);
  set local role authenticated;
  set local search_path = public, extensions;
  execute 'select public.load_orvix_credentials()::text' into v_raw;
  reset search_path;
  reset role;
  v_set := v_raw::jsonb;
  if current_setting('test.earlier_store') = 'rejecting' then
    -- Refuses the AI names, and "contract_" is not among the names it was
    -- made for in production: the account is empty, the devices keep theirs.
    assert v_set = '{}', format('rejecting store after going back: %s', v_set);
  else
    assert v_set @> v_a.stored, format('user a after going back: %s', v_set);
  end if;

  perform pg_temp.sign_in(v_b.user_id);
  set local role authenticated;
  set local search_path = public, extensions;
  execute 'select public.load_orvix_credentials()::text' into v_raw;
  reset search_path;
  reset role;
  assert v_raw::jsonb = '{"contract_torbox":"b"}', format('user b after going back: %s', v_raw);
end;
$$;
select 'rollback checks passed' as result;
