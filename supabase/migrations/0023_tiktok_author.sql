-- A share link's own host is not who made the post.
--
-- A TikTok saved from a share link stores "vt.tiktok.com" as its author until
-- the page is read, and 0016 kept any stored author, so the creator never
-- landed. Now a stored TikTok host gives way to a real name. Everything else
-- is 0021's function unchanged: same signature, security, grants and
-- compare-and-swap. Safe to run twice.
-- To go back: run the apply_bookmark_preview block of 0021 again.
create or replace function public.apply_bookmark_preview(p_id text, p_expected timestamptz, p_preview jsonb)
returns setof public.bookmarks language sql security invoker set search_path = public as $$
  update public.bookmarks set
    title = case when title_edited is true then title else coalesce(nullif(p_preview->>'title',''),title) end,
    body_text = case
      when nullif(body_text,'') is null then nullif(p_preview->>'body_text','')
      when public.bookmark_body_completes(body_text, nullif(p_preview->>'body_text',''))
        then p_preview->>'body_text'
      else body_text end,
    image_url = coalesce(nullif(p_preview->>'image_url',''),image_url),
    author = coalesce(case when author ~* '^([a-z]+\.)?tiktok\.com$' then nullif(p_preview->>'author','') end,
                      author, nullif(p_preview->>'author','')),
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
