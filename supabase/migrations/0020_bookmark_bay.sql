-- Bookmark Bay never changes a library row. A shelf belongs to the player,
-- and entries disappear automatically on hard deletion. Tombstones and
-- recategorized links are scored against the current library on every read.
create table public.bay_links (
  owner_id uuid not null default auth.uid(),
  bookmark_id text not null,
  revisited_at timestamptz,
  shelf text check (shelf in ('Up next','Favorites','Reference','Finished')),
  primary key (owner_id, bookmark_id),
  foreign key (owner_id, bookmark_id) references public.bookmarks(owner_id,id) on delete cascade
);
alter table public.bay_links enable row level security;
create policy "Private Bay shelves" on public.bay_links for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.bay_links to authenticated;

-- A new random, unrelated alias per board. No join permission for a custom
-- topic, and no direct access to another player's membership or profile.
create table public.bay_entries (
  owner_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  topic text not null check (topic in (
    'fashion','grooming','relationships','beauty','health','mentalhealth','truecrime','cars',
    'crafts','diy','home','fooddrink','recipes','history','trades','comedy','pets','cleaning',
    'homestead','garden','outdoors','nature','parenting','babyprep','nutrition','fitness',
    'investing','money','crypto','business','science','marketing','tech','travel','sports',
    'photovideo','creator','coding','news','career','learning','ai','gaming','wellness',
    'anime','music','filmtv','beliefs','books','art'
  )),
  alias_id uuid not null default gen_random_uuid(),
  primary key (owner_id, topic)
);
create index bay_entries_topic on public.bay_entries(topic);
alter table public.bay_entries enable row level security;
create policy "See own entries" on public.bay_entries for select to authenticated using (owner_id = auth.uid());
create policy "Leave a board" on public.bay_entries for delete to authenticated using (owner_id = auth.uid());
create policy "Join a board" on public.bay_entries for insert to authenticated
  with check (owner_id = auth.uid() and exists (
    select 1 from public.bookmarks b where b.owner_id = auth.uid()
      and b.category_id = topic and b.deleted_at is null
  ));
revoke all on public.bay_entries from authenticated;
grant select, delete, insert(topic) on public.bay_entries to authenticated;

-- Only participants can read a board. Compute all three ranks before limiting
-- output so ties and personal ranks stay correct beyond the first 100.
create function public.bay_board(category text) returns jsonb
language sql stable security definer set search_path = '' as $$
  with participants as (
    select e.owner_id, e.alias_id
    from public.bay_entries e
    where e.topic = category and exists (
      select 1 from public.bay_entries me
      where me.owner_id = auth.uid() and me.topic = category
    )
  ), scores as (
    select p.alias_id, p.owner_id = auth.uid() as mine,
      count(*) as saved,
      count(*) filter (where l.revisited_at is not null or exists (
        select 1 from public.bookmark_opens o
        where o.owner_id = p.owner_id and o.bookmark_id = b.id and o.open_count > 0
      )) as visited,
      count(l.shelf) as filed
    from participants p
    join public.bookmarks b on b.owner_id = p.owner_id and b.category_id = category
      and b.deleted_at is null and b.url <> ''
    left join public.bay_links l on l.owner_id = p.owner_id and l.bookmark_id = b.id
    group by p.alias_id, p.owner_id
  ), ranked as (
    select *, rank() over (order by saved desc) as r1,
      rank() over (order by visited desc) as r2,
      rank() over (order by filed desc) as r3,
      row_number() over (order by saved desc, alias_id) as n1,
      row_number() over (order by visited desc, alias_id) as n2,
      row_number() over (order by filed desc, alias_id) as n3
    from scores
  )
  select jsonb_build_object('total', (select count(*) from scores), 'rows',
    coalesce(jsonb_agg(jsonb_build_object(
      'name', 'Sailor ' || upper(left(alias_id::text, 8)), 'mine', mine,
      'scores', array[saved, visited, filed], 'ranks', array[r1, r2, r3]
    )), '[]'::jsonb))
  from ranked where mine or least(n1, n2, n3) <= 100;
$$;
revoke all on function public.bay_board(text) from public;
grant execute on function public.bay_board(text) to authenticated;

-- Only update the fields changed on this device. Replaying an offline open
-- can't overwrite a newer shelf assignment or move a visit backwards.
create function public.bay_record(link_id text, visit timestamptz, set_shelf boolean, new_shelf text)
returns void language sql security invoker set search_path = '' as $$
  insert into public.bay_links (owner_id, bookmark_id, revisited_at, shelf)
  values (auth.uid(), link_id, visit, case when set_shelf then new_shelf end)
  on conflict (owner_id, bookmark_id) do update set
    revisited_at = greatest(bay_links.revisited_at, excluded.revisited_at),
    shelf = case when set_shelf then excluded.shelf else bay_links.shelf end;
$$;
revoke all on function public.bay_record(text,timestamptz,boolean,text) from public;
grant execute on function public.bay_record(text,timestamptz,boolean,text) to authenticated;
