-- The daily quota of Orvix Managed AI Sinhala (`v: 2` requests of the
-- translate-subtitle-si Edge Function).
--
-- Orvix pays for these translations, so every signed-in user has a number of
-- subtitle lines per UTC day. The function charges a batch before it asks
-- the model and gives it back when nothing came. Until these objects exist
-- it refuses every v2 translation with 503 `quota_unavailable`; v1 does not
-- use them.
--
-- A row holds a user, a day and a count, nothing about what was translated.
-- Only the two functions below touch the table, and only the service role
-- can call them. The rows go with the account.

create table if not exists public.orvix_ai_si_v2_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  cues integer not null default 0 check (cues >= 0),
  primary key (user_id, day)
);

alter table public.orvix_ai_si_v2_usage enable row level security;
revoke all on table public.orvix_ai_si_v2_usage from anon, authenticated;

-- Adds p_cues to the user's count for p_day when the total stays within
-- p_limit. p_cues 0 only reads the count. `used` is the count after the call.
create or replace function public.orvix_ai_si_v2_consume_quota(
  p_user_id uuid,
  p_day date,
  p_cues integer,
  p_limit integer
)
returns table (allowed boolean, used integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_used integer;
begin
  insert into public.orvix_ai_si_v2_usage (user_id, day)
  values (p_user_id, p_day)
  on conflict do nothing;

  -- The lock makes batches that arrive together wait for each other.
  select u.cues into v_used
  from public.orvix_ai_si_v2_usage u
  where u.user_id = p_user_id and u.day = p_day
  for update;

  if p_cues > 0 and v_used + p_cues <= p_limit then
    update public.orvix_ai_si_v2_usage u
    set cues = u.cues + p_cues
    where u.user_id = p_user_id and u.day = p_day;
    return query select true, v_used + p_cues;
  else
    return query select p_cues = 0, v_used;
  end if;
end;
$$;

-- Gives back a batch that produced nothing.
create or replace function public.orvix_ai_si_v2_release_quota(
  p_user_id uuid,
  p_day date,
  p_cues integer
)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.orvix_ai_si_v2_usage u
  set cues = greatest(0, u.cues - greatest(0, p_cues))
  where u.user_id = p_user_id and u.day = p_day;
$$;

revoke all on function
  public.orvix_ai_si_v2_consume_quota(uuid, date, integer, integer),
  public.orvix_ai_si_v2_release_quota(uuid, date, integer)
  from public, anon, authenticated;
grant execute on function
  public.orvix_ai_si_v2_consume_quota(uuid, date, integer, integer),
  public.orvix_ai_si_v2_release_quota(uuid, date, integer)
  to service_role;
