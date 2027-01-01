-- Pro: who has it, and which 100 saves are live for someone who doesn't.
--
-- Running this changes nothing for anyone: limits are off, sales are off, and
-- no client asks yet. The switches are in `pro_settings` (see the foot of this
-- file). Run it in the SQL editor rather than `db push`, because production has
-- drifted from these files. Safe to run twice.
--
-- Three rules this encodes:
--   1. The server decides. Clients read one answer, `my_plan()`, and show it.
--      None of these tables can be read or written by a client. It is not on
--      `profiles` because people can write their own profile.
--   2. A save is never refused and never changed. "Waiting" is worked out when
--      asked, from the order saves arrived, and stored nowhere.
--   3. Only Apple's own answer makes someone Pro. A purchase we have heard of
--      but not yet confirmed with Apple is kept (`checked_at` null) and grants
--      nothing until the sweep or the app confirms it.

begin;
-- Give up rather than queue every save behind this if something holds a lock.
set local lock_timeout = '10s';

-- ── When a save arrived ───────────────────────────────────────────────────
-- Never `saved_at`: imports backdate it and re-saving on the web resets it.
--
-- Existing rows take their saved_at, so the oldest save is first in line. This
-- is done by the column's own type change and not by an UPDATE: an UPDATE would
-- fire bookmarks_touch, restamp every row's updated_at, and make every device
-- see its whole library as changed. ALTER TABLE fires no row triggers.
do $arrived$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'bookmarks' and column_name = 'arrived_at') then
    alter table public.bookmarks add column arrived_at timestamptz;
    alter table public.bookmarks alter column arrived_at type timestamptz
      using least(coalesce(saved_at, now()), now());
    alter table public.bookmarks alter column arrived_at set default now();
    alter table public.bookmarks alter column arrived_at set not null;
  end if;
end $arrived$;

comment on column public.bookmarks.arrived_at is
  'When the server first received this save. Set by bookmarks_arrived; whatever a client sends is ignored.';

create index if not exists bookmarks_owner_arrived on public.bookmarks (owner_id, arrived_at, id)
  where deleted_at is null;

-- A new save joins the back. Everything else keeps its place, including Undo.
-- Re-saving something deleted more than an hour ago joins the back again.
-- Touches only arrived_at, so the other bookmarks triggers don't notice it.
create or replace function public.bookmark_arrived()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' or (new.deleted_at is null and old.deleted_at < now() - interval '1 hour') then
    new.arrived_at := clock_timestamp();
  else
    new.arrived_at := old.arrived_at;
  end if;
  return new;
end $$;
revoke all on function public.bookmark_arrived() from public, anon, authenticated;

drop trigger if exists bookmarks_arrived on public.bookmarks;
create trigger bookmarks_arrived before insert or update on public.bookmarks
  for each row execute function public.bookmark_arrived();

-- ── Tables ────────────────────────────────────────────────────────────────
-- One row, the switches.
create table if not exists public.pro_settings (
  id          boolean primary key default true check (id),
  launched_at timestamptz,                       -- accounts made before this stay unlimited, free
  limits_on   boolean not null default false,
  sales_on    boolean not null default false,
  free_limit  int     not null default 100 check (free_limit > 0)
);
insert into public.pro_settings (id) values (true) on conflict (id) do nothing;

-- One row per purchase, as Apple last described it.
create table if not exists public.apple_purchases (
  environment             text not null check (environment in ('Production', 'Sandbox')),
  original_transaction_id text not null,
  user_id           uuid references auth.users on delete set null,   -- null: claimable
  app_account_token uuid,            -- the account Apple says the purchase was made from
  product_id        text not null,
  plan              text not null check (plan in ('monthly', 'yearly', 'lifetime')),
  expires_at        timestamptz,
  grace_until       timestamptz,
  auto_renew        boolean,
  revoked_at        timestamptz,
  moved_at          timestamptz,     -- last "Move Pro to this account"; once a day
  checked_at        timestamptz,     -- when we last had Apple's answer; null = never, so not Pro
  check_after       timestamptz not null default now(),   -- when the sweep should ask again
  failures          int not null default 0,               -- failed asks in a row
  last_error        text,            -- a short code, never a token or an address
  created_at        timestamptz not null default now(),
  primary key (environment, original_transaction_id)
);
create index if not exists apple_purchases_user on public.apple_purchases (user_id);
create index if not exists apple_purchases_due on public.apple_purchases (check_after);

-- What Apple told us, by its own id, so a repeat is done once.
create table if not exists public.apple_notifications (
  notification_uuid       uuid primary key,
  type                    text,
  subtype                 text,
  original_transaction_id text,
  environment             text,
  received_at             timestamptz not null default now(),
  processed_at            timestamptz,       -- set only once it has been dealt with
  error                   text
);

-- By hand, in the SQL editor. 'unlimited' gives Pro. 'limited' treats the
-- account as a new one that can buy, even before launch and before sales are on,
-- so App Review can see the limit and buy; buying still makes it Pro.
create table if not exists public.plan_overrides (
  user_id uuid primary key references auth.users on delete cascade,
  mode    text not null check (mode in ('unlimited', 'limited')),
  note    text
);

alter table public.pro_settings        enable row level security;
alter table public.apple_purchases     enable row level security;
alter table public.apple_notifications enable row level security;
alter table public.plan_overrides      enable row level security;
-- Deliberately no policies and no grants.
revoke all on public.pro_settings, public.apple_purchases,
              public.apple_notifications, public.plan_overrides from public, anon, authenticated;

-- ── Is this purchase good right now? ──────────────────────────────────────
-- Worked out on every read, so nothing has to run at the moment one expires.
-- The spare day covers a renewal that is a little late reaching us.
create or replace function public.apple_purchase_active(p public.apple_purchases)
returns boolean language sql stable set search_path = '' as $$
  select coalesce(
    p.checked_at is not null and p.revoked_at is null
    and (p.plan = 'lifetime' or greatest(p.expires_at, p.grace_until) + interval '1 day' > now()),
    false)
$$;

-- ── The one answer clients read ───────────────────────────────────────────
-- First that applies: given by hand, a purchase, here before launch, limits
-- not on, otherwise free. A purchase comes before "early" so that someone
-- being billed is always shown their plan.
create or replace function public.my_plan()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid   uuid := auth.uid();
  s     public.pro_settings;
  buy   public.apple_purchases;
  given text;
  born  timestamptz;
  why   text;
  ids   text[];
  held  int := 0;
  cap   int;
begin
  if uid is null then raise exception 'sign in first' using errcode = '42501'; end if;

  select * into s from public.pro_settings where id;
  select o.mode into given from public.plan_overrides o where o.user_id = uid;
  select u.created_at into born from auth.users u where u.id = uid;
  select p.* into buy from public.apple_purchases p
   where p.user_id = uid and public.apple_purchase_active(p)
   order by (p.plan = 'lifetime') desc, greatest(p.expires_at, p.grace_until) desc nulls last
   limit 1;

  why := case
    when given = 'unlimited' then 'override'
    when buy.plan is not null then 'purchase'
    when given = 'limited' then 'free'
    when born < s.launched_at then 'early'
    when s.limits_on is not true or s.launched_at is null then 'limits_off'
    else 'free' end;

  if why = 'free' then
    cap := coalesce(s.free_limit, 100);
    select coalesce(array_agg(l.id order by l.arrived_at, l.id), '{}') into ids
      from (select b.id, b.arrived_at from public.bookmarks b
             where b.owner_id = uid and b.deleted_at is null
             order by b.arrived_at, b.id limit cap) l;
    select count(*) into held from public.bookmarks b where b.owner_id = uid and b.deleted_at is null;
    held := held - cardinality(ids);
  end if;

  return jsonb_build_object(
    'unlimited',  why <> 'free',
    'reason',     why,
    'limit',      cap,
    'live_ids',   to_jsonb(ids),
    'waiting',    held,
    'plan',       buy.plan,
    'expires_at', case when buy.plan <> 'lifetime' then greatest(buy.expires_at, buy.grace_until) end,
    'auto_renew', case when buy.plan <> 'lifetime' then buy.auto_renew end,
    -- App Review has to buy before Pro is on sale to anyone else.
    'sales_on',   coalesce(s.sales_on, false) or given is not distinct from 'limited');
end $$;

-- ── For the Apple functions only (service role) ───────────────────────────

-- Save Apple's current answer about one purchase, and settle whose it is.
-- Returns {owner: 'caller'|'other'|'none', active}.
--
-- Whose it is:
--   · the account Apple says it was bought from, if that account exists;
--   · otherwise whoever asks first;
--   · once held, it stays put, except that a NEW buyer named by Apple takes it
--     (one Apple ID keeps one purchase id when it subscribes again, so the
--     person who just paid may not be the one who held it before), or someone
--     taps "Move Pro to this account", at most once a day.
create or replace function public.apple_purchase_record(p jsonb, p_caller uuid default null, p_move boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  env   text := p->>'environment';
  otid  text := p->>'original_transaction_id';
  asked timestamptz := (p->>'checked_at')::timestamptz;   -- when we asked, not when it was answered
  token uuid := (p->>'app_account_token')::uuid;
  r     public.apple_purchases;
  buyer uuid;
  ends  timestamptz;
begin
  if asked is null then raise exception 'checked_at is required'; end if;
  insert into public.apple_purchases (environment, original_transaction_id, product_id, plan)
  values (env, otid, p->>'product_id', p->>'plan')
  on conflict do nothing;
  select * into r from public.apple_purchases
   where environment = env and original_transaction_id = otid for update;

  -- Two asks can finish in the wrong order. The later ask wins.
  if r.checked_at is null or asked >= r.checked_at then
    if token is not null and token is distinct from r.app_account_token then
      select u.id into buyer from auth.users u where u.id = token;
      r.user_id := coalesce(buyer, r.user_id);
      r.app_account_token := token;
    end if;
    r.product_id  := p->>'product_id';
    r.plan        := p->>'plan';
    r.expires_at  := (p->>'expires_at')::timestamptz;
    r.grace_until := (p->>'grace_until')::timestamptz;
    r.auto_renew  := (p->>'auto_renew')::boolean;
    r.revoked_at  := (p->>'revoked_at')::timestamptz;
    r.checked_at  := asked;
    r.failures    := 0;
    r.last_error  := null;
    ends := greatest(r.expires_at, r.grace_until);
    r.check_after := case
      when r.plan = 'lifetime' then now() + interval '7 days'
      when ends > now() then least(ends + interval '10 minutes', now() + interval '7 days')
      -- Apple keeps trying a failed card for 60 days.
      when ends > now() - interval '65 days' then now() + interval '1 day'
      else now() + interval '30 days' end;
  end if;

  if r.user_id is null then
    select u.id into r.user_id from auth.users u where u.id = r.app_account_token;
    r.user_id := coalesce(r.user_id, p_caller);
  end if;
  if p_move and p_caller is not null and r.user_id <> p_caller
     and (r.moved_at is null or r.moved_at < now() - interval '1 day') then
    r.user_id  := p_caller;
    r.moved_at := now();
  end if;

  update public.apple_purchases set
    user_id = r.user_id, app_account_token = r.app_account_token, product_id = r.product_id, plan = r.plan,
    expires_at = r.expires_at, grace_until = r.grace_until, auto_renew = r.auto_renew,
    revoked_at = r.revoked_at, moved_at = r.moved_at, checked_at = r.checked_at,
    check_after = r.check_after, failures = r.failures, last_error = r.last_error
  where environment = env and original_transaction_id = otid;

  return jsonb_build_object(
    'owner', case when r.user_id is null then 'none' when r.user_id = p_caller then 'caller' else 'other' end,
    'active', public.apple_purchase_active(r));
end $$;

-- We hold something Apple signed but could not get its current answer. Keep a
-- note so the sweep asks again even if the app never does. Grants nothing: a
-- new row has no checked_at, and a known one keeps the answer it had.
-- Returns how many asks in a row have failed.
create or replace function public.apple_purchase_failed(p jsonb, p_error text, p_caller uuid default null)
returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  insert into public.apple_purchases (environment, original_transaction_id, product_id, plan, app_account_token, user_id)
  values (p->>'environment', p->>'original_transaction_id', p->>'product_id', p->>'plan',
          (p->>'app_account_token')::uuid,
          coalesce((select u.id from auth.users u where u.id = (p->>'app_account_token')::uuid), p_caller))
  on conflict do nothing;
  update public.apple_purchases
     set failures = failures + 1, last_error = left(p_error, 80),
         check_after = now() + least(power(2, least(failures, 5)), 24) * interval '1 hour' - interval '5 minutes'
   where environment = p->>'environment' and original_transaction_id = p->>'original_transaction_id'
  returning failures into n;
  return n;
end $$;

-- Purchases it is time to ask Apple about. Each is pushed back an hour as it is
-- handed out, so two sweeps never do the same work.
create or replace function public.apple_purchases_due(p_limit int default 50)
returns table (environment text, original_transaction_id text, product_id text, plan text)
language sql security definer set search_path = '' as $$
  update public.apple_purchases a set check_after = now() + interval '55 minutes'
    from (select d.environment, d.original_transaction_id from public.apple_purchases d
           where d.check_after <= now() order by d.check_after
           limit greatest(1, least(p_limit, 500)) for update skip locked) due
   where a.environment = due.environment and a.original_transaction_id = due.original_transaction_id
  returning a.environment, a.original_transaction_id, a.product_id, a.plan
$$;

-- True when this notification has already been dealt with.
create or replace function public.apple_notification_begin(p_uuid uuid, p_type text, p_subtype text, p_environment text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  insert into public.apple_notifications (notification_uuid, type, subtype, environment)
  values (p_uuid, p_type, p_subtype, p_environment) on conflict do nothing;
  return (select n.processed_at is not null from public.apple_notifications n where n.notification_uuid = p_uuid);
end $$;

-- p_error null means done.
create or replace function public.apple_notification_end(p_uuid uuid, p_transaction text, p_error text default null)
returns void language sql security definer set search_path = '' as $$
  update public.apple_notifications
     set original_transaction_id = coalesce(p_transaction, original_transaction_id),
         processed_at = case when p_error is null then now() else processed_at end,
         error = left(p_error, 80)
   where notification_uuid = p_uuid
$$;

-- Which of these have been dealt with, so the sweep can skip them cheaply.
create or replace function public.apple_notifications_seen(p_uuids uuid[])
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(n.notification_uuid), '{}') from public.apple_notifications n
   where n.notification_uuid = any(p_uuids) and n.processed_at is not null
$$;

-- Supabase lets anon and authenticated run new public functions by default.
do $grants$ declare f text; begin
  foreach f in array array[
    'public.apple_purchase_active(public.apple_purchases)',
    'public.apple_purchase_record(jsonb,uuid,boolean)',
    'public.apple_purchase_failed(jsonb,text,uuid)',
    'public.apple_purchases_due(int)',
    'public.apple_notification_begin(uuid,text,text,text)',
    'public.apple_notification_end(uuid,text,text)',
    'public.apple_notifications_seen(uuid[])'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $grants$;
revoke all on function public.my_plan() from public, anon;
grant execute on function public.my_plan() to authenticated;

-- ── The sweep: what Apple's notifications missed ──────────────────────────
-- Hourly, and only once its token exists, so it sleeps until Pro is set up:
--   select vault.create_secret('<random>', 'apple_sweep_token');   -- SQL editor
--   supabase secrets set APPLE_SWEEP_TOKEN=<same random>
select cron.schedule('apple-sweep', '17 * * * *', $$
  select net.http_post(
    url     := 'https://pcjuxnhqxyfvgagnblzv.supabase.co/functions/v1/apple-sweep',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-sweep-token', v.decrypted_secret),
    body    := '{}'::jsonb,
    timeout_milliseconds := 8000)
  from vault.decrypted_secrets v where v.name = 'apple_sweep_token'
$$);

notify pgrst, 'reload schema';
commit;

-- ── Switches ──────────────────────────────────────────────────────────────
--   Sell:        update public.pro_settings set sales_on = true;
--   Launch:      update public.pro_settings set launched_at = coalesce(launched_at, now()), limits_on = true;
--   Limits off:  update public.pro_settings set limits_on = false;
--   Stop sales:  update public.pro_settings set sales_on = false;
-- Never clear launched_at: it is what keeps the early accounts free.
--
-- ── The way back ──────────────────────────────────────────────────────────
-- Switching limits and sales off is enough for almost anything. To remove it
-- all, first set limits_on = false and give devices a day to hear it (one that
-- can't reach my_plan() keeps its last answer), then take the "--~ " off these
-- lines and run them. No save is touched. Once anyone has bought, keep apple_purchases (leave out its line): it is the only
-- record of who paid, though Apple can supply it again through Restore.
--~ begin;
--~ select cron.unschedule('apple-sweep');
--~ drop trigger if exists bookmarks_arrived on public.bookmarks;
--~ drop function if exists public.bookmark_arrived(), public.my_plan(), public.apple_purchase_record(jsonb,uuid,boolean), public.apple_purchase_failed(jsonb,text,uuid), public.apple_purchases_due(int), public.apple_notification_begin(uuid,text,text,text), public.apple_notification_end(uuid,text,text), public.apple_notifications_seen(uuid[]), public.apple_purchase_active(public.apple_purchases);
--~ drop table if exists public.plan_overrides, public.apple_notifications, public.pro_settings;
--~ drop table if exists public.apple_purchases;
--~ alter table public.bookmarks drop column if exists arrived_at;
--~ notify pgrst, 'reload schema';
--~ commit;
