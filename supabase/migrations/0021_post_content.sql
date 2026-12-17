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

-- Text compared on a normalised form, so the same words stored by different
-- clients match: entities decoded, curly quotes folded to straight ones, a
-- no-break space made a space, every link reduced to one token (X may show a
-- link differently in the page than in oEmbed), and whitespace collapsed
-- (iOS keeps line breaks, the web collapses them).
-- Mirrored by norm() in Scripts/test_post_content_sql.mjs.
create or replace function public.bookmark_text_norm(t text)
returns text language sql immutable security invoker set search_path = public as $$
  select btrim(regexp_replace(regexp_replace(
    translate(
      replace(replace(replace(replace(replace(replace(replace(replace(coalesce(t,''),
        '&quot;', '"'), '&#39;', chr(39)), '&#x27;', chr(39)), '&apos;', chr(39)),
        '&lt;', '<'), '&gt;', '>'), '&nbsp;', ' '), '&amp;', '&'),
      '“”„‟″‘’‚‛′' || chr(160),
      '"""""' || repeat(chr(39), 5) || ' '),
    'https?://\S+', '<link>', 'gi'),
    '\s+', ' ', 'g'));
$$;

-- May `next` replace the stored body text `stored`? Only when `stored` is a
-- cut-off version of it:
--  1. drop any trailing run of t.co links, pic.twitter.com / pic.x.com tokens
--     and whitespace (X's oEmbed text, which iOS stores, ends that way);
--  2. what is left must end in "…" or "...";
--  3. normalised, what is left minus that ellipsis is at least 40 characters,
--     the new text is longer than what is left, and begins with it.
-- A text that does not look cut is never replaced.
-- Mirrored by bodyCompletes() in Scripts/test_post_content_sql.mjs.
create or replace function public.bookmark_body_completes(stored text, next text)
returns boolean language plpgsql immutable security invoker set search_path = public as $$
declare
  cut text;
  stem text;
  whole text;
begin
  if stored is null or next is null then return false; end if;
  cut := regexp_replace(stored, '(\s*(https?://t\.co/\S*|(https?://)?pic\.(twitter|x)\.com/\S*))+\s*$', '', 'i');
  cut := regexp_replace(cut, '\s+$', '');
  if right(cut, 1) = '…' then stem := left(cut, length(cut) - 1);
  elsif right(cut, 3) = '...' then stem := left(cut, length(cut) - 3);
  else return false;
  end if;
  stem := public.bookmark_text_norm(stem);
  whole := public.bookmark_text_norm(next);
  return length(stem) >= 40
    and length(whole) > length(public.bookmark_text_norm(cut))
    and starts_with(whole, stem);
end;
$$;
revoke all on function public.bookmark_text_norm(text) from public;
revoke all on function public.bookmark_body_completes(text,text) from public;
grant execute on function public.bookmark_text_norm(text) to authenticated;
grant execute on function public.bookmark_body_completes(text,text) to authenticated;

-- Same signature, security and grants as 0016; still a compare-and-swap that
-- a manual edit made during the fetch wins. Three additions:
--  1. posted_at and avatar_url are filled when still empty, never replaced
--     (a malformed posted_at is ignored, not an error);
--  2. a stored body_text is replaced only when bookmark_body_completes() says
--     it is a cut-off version of the new one; an empty one is filled as before;
--  3. nothing else changes.
-- To go back: run the apply_bookmark_preview block of 0016 again (the two
-- helpers above can stay; nothing else uses them).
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
