-- What a saved post says, kept with the bookmark so every device shows it.
-- Optional and additive: nothing reads these columns until a client sends
-- them, and every client works without them. Safe to run twice.
--
--   posted_at       when the post was published (X: from the post itself)
--   avatar_url      the author's picture
--   summary         a one-line summary of the post
--   summary_source  'post' (the post's own words) or 'ai' (written by the
--                   categoriser; always shown as AI-written), or null
alter table public.bookmarks
  add column if not exists posted_at timestamptz,
  add column if not exists avatar_url text,
  add column if not exists summary text,
  add column if not exists summary_source text check (summary_source in ('post','ai'));

-- Same signature, security and grants as 0016; still a compare-and-swap that
-- a manual edit made during the fetch wins. Three additions:
--  1. posted_at and avatar_url are filled when still empty, never replaced
--     (a malformed posted_at is ignored, not an error);
--  2. a new body_text replaces the stored one only when the stored one is a
--     truncation of it: the stored text ends in "…" or "...", and the new
--     text is longer and begins with the stored text minus that ellipsis
--     (the same rule as truncationReplaces() in Scripts/test_post_content_sql.mjs);
--  3. nothing else changes.
-- To go back: run the apply_bookmark_preview block of 0016 again.
create or replace function public.apply_bookmark_preview(p_id text, p_expected timestamptz, p_preview jsonb)
returns setof public.bookmarks language sql security invoker set search_path = public as $$
  update public.bookmarks set
    title = case when title_edited is true then title else coalesce(nullif(p_preview->>'title',''),title) end,
    body_text = case
      when nullif(body_text,'') is null then nullif(p_preview->>'body_text','')
      when (right(body_text,1) = '…' or right(body_text,3) = '...')
        and length(coalesce(p_preview->>'body_text','')) > length(body_text)
        and starts_with(p_preview->>'body_text',
              case when right(body_text,1) = '…' then left(body_text, length(body_text)-1)
                   else left(body_text, length(body_text)-3) end)
        then p_preview->>'body_text'
      else body_text end,
    image_url = coalesce(nullif(p_preview->>'image_url',''),image_url),
    author = coalesce(author,nullif(p_preview->>'author','')),
    -- jsonpath's datetime() in silent mode yields null, never an error, for
    -- text that is not a real date ("2026-02-30", "soon"), so a bad value
    -- cannot fail the whole save. The prefix check keeps out bare times.
    posted_at = coalesce(posted_at, case
      when p_preview->>'posted_at' ~ '^\d{4}-\d{2}-\d{2}'
        then (jsonb_path_query_first(p_preview, '$.posted_at.datetime()', '{}', true) #>> '{}')::timestamptz end),
    avatar_url = coalesce(avatar_url, nullif(p_preview->>'avatar_url','')),
    enrichment_version = (p_preview->>'enrichment_version')::integer,
    enrichment_attempts = coalesce(enrichment_attempts,0)+1,
    enrichment_attempted_at = now(), updated_at = now()
  where owner_id = auth.uid() and id = p_id and updated_at = p_expected and deleted_at is null
  returning *;
$$;
revoke all on function public.apply_bookmark_preview(text,timestamptz,jsonb) from public;
grant execute on function public.apply_bookmark_preview(text,timestamptz,jsonb) to authenticated;
