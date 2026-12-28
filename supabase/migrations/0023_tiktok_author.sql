-- A share link's own host is not who made the post.
--
-- A TikTok saved from a share link stores "vt.tiktok.com" as its author until
-- the page is read, and apply_bookmark_preview kept any stored author, so the
-- creator never landed. Now a stored TikTok host gives way to a real name.
--
-- Changes that one line of whichever version is installed: 0021 is an optional
-- step and may not be. Signature, security, grants and compare-and-swap stay.
-- Safe to run twice; run it again if 0021 is applied after it.
-- To go back: run the apply_bookmark_preview block of 0016 (or 0021) again.
do $patch$
declare
  def text := pg_get_functiondef('public.apply_bookmark_preview(text,timestamptz,jsonb)'::regprocedure);
  was constant text := $q$author = coalesce(author,nullif(p_preview->>'author',''))$q$;
  now_is constant text := $q$author = coalesce(case when author ~* '^([a-z]+\.)?tiktok\.com$' then nullif(p_preview->>'author','') end, author, nullif(p_preview->>'author',''))$q$;
begin
  if position(now_is in def) > 0 then return; end if;
  if position(was in def) = 0 then raise exception 'apply_bookmark_preview: author line not found'; end if;
  execute replace(def, was, now_is);
end;
$patch$;
