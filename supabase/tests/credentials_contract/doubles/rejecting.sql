-- TEST DOUBLE with the WRONG contract: save refuses a set with a name it does
-- not know, so one new name also stops every other credential from syncing.
-- Applied on top of replacing.sql; selfcheck.sh expects contract_test.sql to
-- fail against it. Not production code.
create or replace function public.save_orvix_credentials(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if exists (select 1 from jsonb_object_keys(p_payload) k
              where k not like 'contract\_%') then
    raise exception 'Unsupported credential' using errcode = '22023';
  end if;
  insert into public.orvix_user_credentials (user_id, payload, updated_at)
  values (auth.uid(),
          encode(extensions.pgp_sym_encrypt(p_payload::text,
                 'orvix-contract-selfcheck-test-key'), 'base64'),
          now())
  on conflict (user_id) do update
    set payload = excluded.payload, updated_at = excluded.updated_at;
end;
$$;
