-- TEST DOUBLE with the WRONG contract: save keeps only the credential names
-- it knows and drops the rest without an error. Applied on top of
-- replacing.sql; selfcheck.sh expects contract_test.sql to fail against it.
-- Not production code.
create or replace function public.save_orvix_credentials(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_known jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into v_known
    from jsonb_each(p_payload) where key like 'contract\_%';
  insert into public.orvix_user_credentials (user_id, payload, updated_at)
  values (auth.uid(),
          encode(extensions.pgp_sym_encrypt(v_known::text,
                 'orvix-contract-selfcheck-test-key'), 'base64'),
          now())
  on conflict (user_id) do update
    set payload = excluded.payload, updated_at = excluded.updated_at;
end;
$$;
