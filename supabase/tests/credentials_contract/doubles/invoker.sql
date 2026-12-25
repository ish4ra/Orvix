-- TEST DOUBLE. A store that leaves everything to its caller: it runs with the
-- caller's rights, only row level security keeps users apart, its names are
-- resolved through the caller's search path, and it takes and returns JSON
-- text. Moving it behind another function must not change any of that: run as
-- the table owner, its load would return somebody else's row. Not production
-- code.
create table public.orvix_user_credentials (
  user_id uuid primary key references auth.users(id) on delete cascade,
  payload text not null,
  updated_at timestamptz not null default now()
);
alter table public.orvix_user_credentials enable row level security;
revoke all on public.orvix_user_credentials from anon;
grant select, insert, update, delete on public.orvix_user_credentials to authenticated;
create policy "Own credentials only" on public.orvix_user_credentials
  to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

create function public.save_orvix_credentials(p_payload text) returns void
language plpgsql
as $$
begin
  insert into orvix_user_credentials (user_id, payload)
  values (auth.uid(), encode(pgp_sym_encrypt(p_payload,
    'orvix-contract-selfcheck-test-key'), 'base64'))
  on conflict (user_id) do update set payload = excluded.payload;
end;
$$;

create function public.load_orvix_credentials() returns text
language plpgsql
as $$
declare
  v_payload text;
begin
  select pgp_sym_decrypt(decode(payload, 'base64'), 'orvix-contract-selfcheck-test-key')
    into v_payload from orvix_user_credentials;
  return v_payload;
end;
$$;

revoke all on function public.save_orvix_credentials(text) from public, anon;
revoke all on function public.load_orvix_credentials() from public, anon;
grant execute on function public.save_orvix_credentials(text) to authenticated;
grant execute on function public.load_orvix_credentials() to authenticated;
