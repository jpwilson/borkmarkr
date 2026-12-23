-- When someone finishes making an account: a note to JP, and one welcome email
-- to them an hour later. Both are sent by the `notify` function.
--
-- "Finishes" is the moment the address is confirmed, not the moment the row
-- appears: asking for a code creates the row, so a typo or a stranger's address
-- would otherwise be welcomed. Google accounts arrive already confirmed.
--
-- Applying this file is the on switch. Order matters: deploy `notify` and
-- publish the new /privacy wording first. Accounts that already exist are never
-- mailed, because nothing about them changes from unconfirmed to confirmed.
-- Off switch: drop trigger account_welcome_insert on auth.users;
--             drop trigger account_welcome_update on auth.users;

create or replace function public.notify_account()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare tok text; recent int;
begin
  -- Resend's free plan stops at 100 emails a day, sign-in codes included. An
  -- account costs three (code, note, welcome), so past 20 in a day the extras
  -- stop and the rest is left for the codes. Raise this with the Resend plan.
  select count(*) into recent from auth.users where email_confirmed_at > now() - interval '24 hours';
  if recent > 20 or new.email is null then return null; end if;
  select decrypted_secret into tok from vault.decrypted_secrets where name = 'notify_token';
  if tok is null then return null; end if;
  perform net.http_post(
    url     := 'https://pcjuxnhqxyfvgagnblzv.supabase.co/functions/v1/notify',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-token', tok),
    body    := jsonb_build_object('kind', 'account', 'user_id', new.id, 'email', new.email,
                                  'provider', new.raw_app_meta_data->>'provider', 'at', now()),
    timeout_milliseconds := 8000);
  return null;
exception when others then
  return null;   -- an email must never be the reason a sign-up fails
end $$;

revoke all on function public.notify_account() from public, anon, authenticated;

drop trigger if exists account_welcome_insert on auth.users;
create trigger account_welcome_insert
  after insert on auth.users
  for each row when (new.email_confirmed_at is not null)
  execute function public.notify_account();

drop trigger if exists account_welcome_update on auth.users;
create trigger account_welcome_update
  after update of email_confirmed_at on auth.users
  for each row when (old.email_confirmed_at is null and new.email_confirmed_at is not null)
  execute function public.notify_account();
