create extension if not exists pgcrypto with schema extensions;
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

create table if not exists public.wishlists (
  id text primary key,
  items jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.wishlists enable row level security;
revoke all on public.wishlists from anon, authenticated;

create or replace function public.get_wishlists(ids text[])
returns table (id text, items jsonb)
language sql
stable
security definer
set search_path = public
as $$
  select w.id, w.items
  from public.wishlists w
  where w.id = any (ids[1:100]);
$$;

create or replace function public.save_wishlist(secret text, items jsonb)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  wid text;
  old jsonb;
  pid uuid;
begin
  if secret is null or length(secret) < 16 or length(secret) > 64 then
    raise exception 'invalid secret';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) > 10 or length(items::text) > 8000 then
    raise exception 'invalid items';
  end if;
  wid := encode(extensions.digest(secret, 'sha256'), 'hex');
  select w.items into old from public.wishlists w where w.id = wid;
  insert into public.wishlists (id, items, updated_at)
  values (wid, save_wishlist.items, now())
  on conflict (id) do update set items = excluded.items, updated_at = now();
  if old is distinct from save_wishlist.items then
    select p.id into pid
    from public.people p
    join public.games g on g.id = p.game_id
    where p.rid = wid and g.drawn_at is not null;
    if pid is not null then
      insert into public.push_outbox (person_id, due, first_at)
      values (pid, public.tree_now() + interval '5 minutes', public.tree_now())
      on conflict (person_id) do update
      set due = least(push_outbox.first_at + interval '30 minutes', public.tree_now() + interval '5 minutes');
    end if;
  end if;
end;
$$;

revoke execute on function public.get_wishlists(text[]) from public;
revoke execute on function public.save_wishlist(text, jsonb) from public;
grant execute on function public.get_wishlists(text[]) to anon, authenticated;
grant execute on function public.save_wishlist(text, jsonb) to anon, authenticated;

create table if not exists public.games (
  id uuid primary key default gen_random_uuid(),
  admin_hash text unique not null,
  join_key text unique not null,
  name text not null default '',
  budget text not null default '',
  date text not null default '',
  msg text not null default '',
  lang text not null default 'es' check (lang in ('es', 'en')),
  drawn_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.people (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references public.games on delete cascade,
  name text not null,
  note text not null default '',
  key text unique not null,
  rid text unique not null,
  self_joined boolean not null default false,
  recipient_id uuid references public.people on delete set null,
  sent boolean not null default false,
  opened_at timestamptz,
  created_at timestamptz not null default now(),
  seq bigint generated always as identity
);

create unique index if not exists people_game_name on public.people (game_id, lower(name));

create table if not exists public.rules (
  game_id uuid not null references public.games on delete cascade,
  a uuid not null references public.people on delete cascade,
  b uuid not null references public.people on delete cascade,
  check (a < b),
  primary key (game_id, a, b)
);

alter table public.games enable row level security;
alter table public.people enable row level security;
alter table public.rules enable row level security;
revoke all on public.games from anon, authenticated;
revoke all on public.people from anon, authenticated;
revoke all on public.rules from anon, authenticated;

alter table public.games add column if not exists tz text;
alter table public.games add column if not exists room text unique;
alter table public.games add column if not exists tree_cap int;
alter table public.games add column if not exists tree_from date;
alter table public.games add column if not exists reveal_at timestamptz;
alter table public.games add column if not exists star_at timestamptz;

create table if not exists public.decorations (
  game_id uuid not null references public.games on delete cascade,
  spot int not null,
  kind text not null,
  person_id uuid references public.people on delete set null,
  day date not null,
  created_at timestamptz not null default now(),
  primary key (game_id, spot)
);
create index if not exists decorations_person_day on public.decorations (person_id, day);
alter table public.decorations drop constraint if exists decorations_kind_check;
alter table public.decorations add constraint decorations_kind_check check (kind ~ '^[a-z]{2,16}$');
alter table public.decorations add column if not exists rot real not null default 0;

create table if not exists public.presents (
  person_id uuid primary key references public.people on delete cascade,
  game_id uuid not null references public.games on delete cascade,
  paper smallint not null check (paper between 0 and 44),
  ribbon smallint not null check (ribbon between 0 and 6),
  created_at timestamptz not null default now()
);

alter table public.presents add column if not exists x real;
alter table public.presents add column if not exists z real;
alter table public.presents add column if not exists ry real;
alter table public.presents add column if not exists moved_at timestamptz;
alter table public.presents add column if not exists neg boolean not null default false;
alter table public.presents drop constraint if exists presents_paper_check;
alter table public.presents add constraint presents_paper_check check (paper between 0 and 44);
alter table public.presents drop constraint if exists presents_ribbon_check;
alter table public.presents add constraint presents_ribbon_check check (ribbon between 0 and 6);

alter table public.decorations enable row level security;
alter table public.presents enable row level security;
revoke all on public.decorations from anon, authenticated;
revoke all on public.presents from anon, authenticated;

create or replace function public.new_key()
returns text
language sql
volatile
set search_path = public, extensions
as $$
  select translate(encode(extensions.gen_random_bytes(16), 'base64'), '+/=', '-_');
$$;

create or replace function public.trim_name(raw text)
returns text
language sql
immutable
as $$
  select regexp_replace(coalesce(raw, ''), '^\s+|\s+$', '', 'g');
$$;

create or replace function public.check_details(details jsonb, lang text)
returns void
language plpgsql
as $$
begin
  if details is not null and jsonb_typeof(details) <> 'object' then
    raise exception 'invalid details';
  end if;
  if char_length(coalesce(details->>'name', '')) > 80
    or char_length(coalesce(details->>'budget', '')) > 40
    or char_length(coalesce(details->>'date', '')) > 60
    or char_length(coalesce(details->>'msg', '')) > 400 then
    raise exception 'details too long';
  end if;
  if lang is null or lang not in ('es', 'en') then
    raise exception 'invalid lang';
  end if;
end;
$$;

create or replace function public.lock_game(admin_key text)
returns uuid
language sql
volatile
set search_path = public, extensions
as $$
  select g.id
  from public.games g
  where g.admin_hash = encode(extensions.digest(lock_game.admin_key, 'sha256'), 'hex')
  for update;
$$;

create or replace function public.tree_now()
returns timestamptz
language sql
stable
as $$
  select now();
$$;

create or replace function public.valid_tz(tz text)
returns boolean
language sql
stable
as $$
  select valid_tz.tz is not null and exists (select 1 from pg_timezone_names z where z.name = valid_tz.tz);
$$;

drop function if exists public.reveal_info(uuid);

create or replace function public.star_info(gid uuid)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'starred', g.star_at is not null and public.tree_now() >= g.star_at,
    'star_at', g.star_at,
    'presents', (select count(*) from public.presents pr where pr.game_id = g.id),
    'people', (select count(*) from public.people p where p.game_id = g.id)
  )
  from public.games g where g.id = star_info.gid and g.drawn_at is not null;
$$;

create or replace function public.maybe_star(gid uuid)
returns void
language sql
volatile
as $$
  update public.games g set star_at = public.tree_now() + interval '5 seconds'
  where g.id = maybe_star.gid and g.star_at is null and g.drawn_at is not null and g.tree_cap is not null
    and exists (select 1 from public.people p where p.game_id = g.id)
    and not exists (
      select 1 from public.people p
      where p.game_id = g.id and not exists (select 1 from public.presents pr where pr.person_id = p.id)
    );
$$;

create or replace function public.clear_draw(gid uuid)
returns void
language sql
volatile
as $$
  update public.people p set recipient_id = null, opened_at = null where p.game_id = clear_draw.gid;
  update public.games g set drawn_at = null where g.id = clear_draw.gid;
  update public.games g set star_at = null where g.id = clear_draw.gid and g.star_at > public.tree_now();
$$;

create or replace function public.is_drawn(gid uuid)
returns boolean
language sql
stable
as $$
  select g.drawn_at is not null from public.games g where g.id = is_drawn.gid;
$$;

create or replace function public.game_payload(gid uuid)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', g.id,
    'join_key', g.join_key,
    'lang', g.lang,
    'details', jsonb_build_object('name', g.name, 'budget', g.budget, 'date', g.date, 'msg', g.msg),
    'drawn', g.drawn_at is not null,
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'note', p.note, 'key', p.key, 'rid', p.rid,
        'self', p.self_joined, 'sent', p.sent, 'opened', p.opened_at is not null,
        'wish', exists (select 1 from public.wishlists w where w.id = p.rid and jsonb_typeof(w.items) = 'array' and jsonb_array_length(w.items) > 0)
      ) order by p.seq)
      from public.people p where p.game_id = g.id), '[]'::jsonb),
    'rules', coalesce((
      select jsonb_agg(jsonb_build_array(r.a, r.b) order by least(pa.seq, pb.seq), greatest(pa.seq, pb.seq))
      from public.rules r
      join public.people pa on pa.id = r.a
      join public.people pb on pb.id = r.b
      where r.game_id = g.id), '[]'::jsonb),
    'star', public.star_info(g.id)
  )
  from public.games g
  where g.id = game_payload.gid;
$$;

create or replace function public.create_game(admin_key text, details jsonb, lang text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid;
begin
  if admin_key is null or char_length(admin_key) < 16 or char_length(admin_key) > 64 then
    raise exception 'invalid admin key';
  end if;
  perform public.check_details(details, create_game.lang);
  insert into public.games (admin_hash, join_key, name, budget, date, msg, lang)
  values (
    encode(extensions.digest(create_game.admin_key, 'sha256'), 'hex'),
    public.new_key(),
    coalesce(details->>'name', ''),
    coalesce(details->>'budget', ''),
    coalesce(details->>'date', ''),
    coalesce(details->>'msg', ''),
    create_game.lang
  )
  returning id into gid;
  return public.game_payload(gid);
end;
$$;

create or replace function public.get_game(admin_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  gid uuid;
begin
  select g.id into gid
  from public.games g
  where g.admin_hash = encode(extensions.digest(get_game.admin_key, 'sha256'), 'hex');
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return public.game_payload(gid);
end;
$$;

create or replace function public.update_game(admin_key text, details jsonb, lang text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(update_game.admin_key);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform public.check_details(details, update_game.lang);
  update public.games g set
    name = coalesce(details->>'name', g.name),
    budget = coalesce(details->>'budget', g.budget),
    date = coalesce(details->>'date', g.date),
    msg = coalesce(details->>'msg', g.msg),
    lang = update_game.lang
  where g.id = gid;
  return public.game_payload(gid);
end;
$$;

create or replace function public.add_people(admin_key text, names jsonb, reset_draw boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(add_people.admin_key);
  fresh text[] := '{}';
  dups jsonb := '[]'::jsonb;
  elem jsonb;
  nm text;
  k text;
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if names is null or jsonb_typeof(names) <> 'array' or jsonb_array_length(names) > 100 then
    raise exception 'invalid names';
  end if;
  for elem in select e from jsonb_array_elements(names) e loop
    if jsonb_typeof(elem) <> 'string' then
      raise exception 'invalid names';
    end if;
    nm := public.trim_name(elem #>> '{}');
    if nm = '' then
      continue;
    end if;
    if char_length(nm) > 40 then
      raise exception 'name too long';
    end if;
    if lower(nm) = any (select lower(f) from unnest(fresh) f)
      or exists (select 1 from public.people p where p.game_id = gid and lower(p.name) = lower(nm)) then
      dups := dups || to_jsonb(nm);
    else
      fresh := fresh || nm;
    end if;
  end loop;
  if cardinality(fresh) > 0 then
    if (select count(*) from public.people p where p.game_id = gid) + cardinality(fresh) > 100 then
      return jsonb_build_object('error', 'full');
    end if;
    if public.is_drawn(gid) then
      if not coalesce(reset_draw, false) then
        return jsonb_build_object('error', 'drawn');
      end if;
      perform public.clear_draw(gid);
    end if;
    foreach nm in array fresh loop
      k := public.new_key();
      insert into public.people (game_id, name, key, rid)
      values (gid, nm, k, encode(extensions.digest(k, 'sha256'), 'hex'));
    end loop;
  end if;
  return public.game_payload(gid) || jsonb_build_object('duplicates', dups);
end;
$$;

create or replace function public.remove_person(admin_key text, person_id uuid, reset_draw boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(remove_person.admin_key);
  prid text;
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select p.rid into prid from public.people p where p.id = person_id and p.game_id = gid;
  if prid is null then
    return public.game_payload(gid);
  end if;
  if public.is_drawn(gid) then
    if not coalesce(reset_draw, false) then
      return jsonb_build_object('error', 'drawn');
    end if;
    perform public.clear_draw(gid);
  end if;
  delete from public.wishlists w where w.id = prid;
  delete from public.people p where p.id = person_id and p.game_id = gid;
  return public.game_payload(gid);
end;
$$;

create or replace function public.set_note(admin_key text, person_id uuid, note text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(set_note.admin_key);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if char_length(coalesce(set_note.note, '')) > 160 then
    raise exception 'note too long';
  end if;
  update public.people p set note = coalesce(set_note.note, '')
  where p.id = person_id and p.game_id = gid;
  return public.game_payload(gid);
end;
$$;

create or replace function public.add_rule(admin_key text, a uuid, b uuid, reset_draw boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(add_rule.admin_key);
  lo uuid := least(add_rule.a, add_rule.b);
  hi uuid := greatest(add_rule.a, add_rule.b);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if lo is null or lo = hi then
    raise exception 'invalid rule';
  end if;
  if (select count(*) from public.people p where p.game_id = gid and p.id in (lo, hi)) < 2 then
    return public.game_payload(gid);
  end if;
  if exists (select 1 from public.rules r where r.game_id = gid and r.a = lo and r.b = hi) then
    return public.game_payload(gid);
  end if;
  if (select count(*) from public.rules r where r.game_id = gid) >= 200 then
    return jsonb_build_object('error', 'full');
  end if;
  if public.is_drawn(gid) then
    if not coalesce(reset_draw, false) then
      return jsonb_build_object('error', 'drawn');
    end if;
    perform public.clear_draw(gid);
  end if;
  insert into public.rules (game_id, a, b) values (gid, lo, hi);
  return public.game_payload(gid);
end;
$$;

create or replace function public.remove_rule(admin_key text, a uuid, b uuid, reset_draw boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(remove_rule.admin_key);
  lo uuid := least(remove_rule.a, remove_rule.b);
  hi uuid := greatest(remove_rule.a, remove_rule.b);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if not exists (select 1 from public.rules r where r.game_id = gid and r.a = lo and r.b = hi) then
    return public.game_payload(gid);
  end if;
  if public.is_drawn(gid) then
    if not coalesce(reset_draw, false) then
      return jsonb_build_object('error', 'drawn');
    end if;
    perform public.clear_draw(gid);
  end if;
  delete from public.rules r where r.game_id = gid and r.a = lo and r.b = hi;
  return public.game_payload(gid);
end;
$$;

create or replace function public.cancel_draw(admin_key text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(cancel_draw.admin_key);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform public.clear_draw(gid);
  return public.game_payload(gid);
end;
$$;

create or replace function public.mark_sent(admin_key text, person_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(mark_sent.admin_key);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  update public.people p set sent = true where p.id = person_id and p.game_id = gid;
  return public.game_payload(gid);
end;
$$;

create or replace function public.delete_game(admin_key text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(delete_game.admin_key);
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  delete from public.wishlists w where w.id in (select p.rid from public.people p where p.game_id = gid);
  delete from public.games g where g.id = gid;
  return jsonb_build_object('deleted', true);
end;
$$;

create or replace function public.get_join(join_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  gm public.games;
begin
  select g.* into gm from public.games g where g.join_key = get_join.join_key;
  if gm.id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object(
    'name', gm.name, 'budget', gm.budget, 'date', gm.date, 'msg', gm.msg, 'lang', gm.lang,
    'closed', gm.drawn_at is not null,
    'count', (select count(*) from public.people p where p.game_id = gm.id)
  );
end;
$$;

create or replace function public.join_game(join_key text, name text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gm public.games;
  nm text := public.trim_name(join_game.name);
  k text;
begin
  select g.* into gm from public.games g where g.join_key = join_game.join_key for update;
  if gm.id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if gm.drawn_at is not null then
    return jsonb_build_object('error', 'closed');
  end if;
  if nm = '' or char_length(nm) > 40 then
    return jsonb_build_object('error', 'invalid');
  end if;
  if exists (select 1 from public.people p where p.game_id = gm.id and lower(p.name) = lower(nm)) then
    return jsonb_build_object('error', 'duplicate');
  end if;
  if (select count(*) from public.people p where p.game_id = gm.id) >= 100 then
    return jsonb_build_object('error', 'full');
  end if;
  k := public.new_key();
  insert into public.people (game_id, name, key, rid, self_joined)
  values (gm.id, nm, k, encode(extensions.digest(k, 'sha256'), 'hex'), true);
  return jsonb_build_object('key', k);
end;
$$;

create or replace function public.get_me(person_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  me public.people;
  gm public.games;
  rc public.people;
begin
  select p.* into me from public.people p where p.key = get_me.person_key;
  if me.id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = me.game_id;
  if gm.drawn_at is not null and me.recipient_id is not null then
    select p.* into rc from public.people p where p.id = me.recipient_id;
  end if;
  return jsonb_build_object(
    'name', me.name,
    'lang', gm.lang,
    'details', jsonb_build_object('name', gm.name, 'budget', gm.budget, 'date', gm.date, 'msg', gm.msg),
    'drawn', gm.drawn_at is not null,
    'tz', case when public.valid_tz(gm.tz) then gm.tz end,
    'recipient', case when rc.id is null then null
      else jsonb_build_object('name', rc.name, 'note', rc.note, 'rid', rc.rid) end
  );
end;
$$;

create or replace function public.mark_opened(person_key text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
begin
  select p.id, p.game_id into pid, gid from public.people p where p.key = mark_opened.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform 1 from public.games g where g.id = gid for update;
  update public.people p set opened_at = coalesce(p.opened_at, now())
  where p.id = pid and exists (select 1 from public.games g where g.id = gid and g.drawn_at is not null);
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.size_tree(gid uuid, tz text)
returns void
language plpgsql
as $$
declare
  gm public.games;
  today date;
  xmas date;
  days int;
  placed int;
  n int;
  new_cap int;
  olds int[];
  news int[] := '{}';
  o int;
  i int := 0;
  prev int := -1;
  tgt int;
begin
  select g.* into gm from public.games g where g.id = size_tree.gid;
  if gm.id is null then
    return;
  end if;
  if gm.star_at is not null and public.tree_now() >= gm.star_at then
    return;
  end if;
  if public.valid_tz(size_tree.tz) then
    gm.tz := size_tree.tz;
  elsif not public.valid_tz(gm.tz) then
    gm.tz := 'UTC';
  end if;
  today := (public.tree_now() at time zone gm.tz)::date;
  if gm.reveal_at is null then
    xmas := make_date(extract(year from today)::int, 12, 25);
    if today >= xmas then
      xmas := make_date(extract(year from today)::int + 1, 12, 25);
    end if;
    gm.reveal_at := xmas::timestamp at time zone gm.tz;
  end if;
  days := least(25, greatest(1, ceil(extract(epoch from gm.reveal_at - (today::timestamp at time zone gm.tz)) / 86400)::int));
  select count(*) into placed from public.decorations d where d.game_id = gm.id;
  select count(*) into n from public.people p where p.game_id = gm.id;
  new_cap := placed + n * days * 3;
  if gm.tree_cap is not null and placed > 0 and new_cap <> gm.tree_cap then
    select array_agg(d.spot order by d.spot) into olds from public.decorations d where d.game_id = gm.id;
    foreach o in array olds loop
      i := i + 1;
      tgt := floor(o::bigint * new_cap / gm.tree_cap)::int;
      tgt := greatest(tgt, prev + 1);
      tgt := least(tgt, new_cap - (placed - i) - 1);
      news := news || tgt;
      prev := tgt;
    end loop;
    update public.decorations d set spot = -1 - d.spot where d.game_id = gm.id;
    update public.decorations d set spot = m.ns
    from unnest(olds, news) as m(os, ns)
    where d.game_id = gm.id and d.spot = -1 - m.os;
  end if;
  update public.games g set
    tz = gm.tz,
    reveal_at = gm.reveal_at,
    tree_cap = new_cap,
    tree_from = coalesce(g.tree_from, today),
    room = coalesce(g.room, public.new_key())
  where g.id = gm.id;
end;
$$;

create or replace function public.tree_payload(gid uuid, pid uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  gm public.games;
  nw timestamptz := public.tree_now();
  today date;
  starred boolean;
  mine jsonb;
begin
  select g.* into gm from public.games g where g.id = tree_payload.gid;
  today := (nw at time zone gm.tz)::date;
  starred := gm.star_at is not null and nw >= gm.star_at;
  select coalesce(jsonb_agg(d.spot order by d.spot), '[]'::jsonb) into mine
  from public.decorations d
  where d.game_id = gm.id and tree_payload.pid is not null and d.person_id = tree_payload.pid and d.day = today;
  return jsonb_build_object(
    'name', gm.name,
    'lang', gm.lang,
    'tz', gm.tz,
    'room', gm.room,
    'people', (select count(*) from public.people p where p.game_id = gm.id),
    'cap', gm.tree_cap,
    'day', today - gm.tree_from + 1,
    'now', nw,
    'today', to_char(today, 'YYYY-MM-DD'),
    'day_end', (today + 1)::timestamp at time zone gm.tz,
    'star_at', gm.star_at,
    'starred', starred,
    'decor', coalesce((
      select jsonb_agg(jsonb_build_array(d.kind, d.spot, d.rot) order by d.spot)
      from public.decorations d where d.game_id = gm.id), '[]'::jsonb),
    'mine', mine,
    'left', case when tree_payload.pid is null then 0 else greatest(0, 3 - jsonb_array_length(mine)) end,
    'presents', coalesce((
      select jsonb_agg(jsonb_build_array(o.paper, o.ribbon, o.x, o.z, o.ry, o.rk, o.neg) order by o.rk)
      from (
        select pr.*, row_number() over (order by coalesce(pr.moved_at, pr.created_at), pr.person_id) as rk
        from public.presents pr where pr.game_id = gm.id
      ) o
      where tree_payload.pid is null or o.person_id <> tree_payload.pid), '[]'::jsonb),
    'my_present', case when tree_payload.pid is null then null else (
      select jsonb_build_array(o.paper, o.ribbon, o.x, o.z, o.ry, o.rk, o.neg)
      from (
        select pr.*, row_number() over (order by coalesce(pr.moved_at, pr.created_at), pr.person_id) as rk
        from public.presents pr where pr.game_id = gm.id
      ) o
      where o.person_id = tree_payload.pid) end
  );
end;
$$;

create or replace function public.get_tree(person_key text, tz text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
begin
  select p.id, p.game_id into pid, gid from public.people p where p.key = get_tree.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid;
  if gm.drawn_at is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  if gm.tree_cap is null then
    select g.* into gm from public.games g where g.id = gid for update;
    if gm.drawn_at is null then
      return jsonb_build_object('error', 'not_drawn');
    end if;
    if gm.tree_cap is null then
      perform public.size_tree(gid, get_tree.tz);
    end if;
  end if;
  return public.tree_payload(gid, pid);
end;
$$;

create or replace function public.get_game_tree(admin_key text, tz text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gm public.games;
begin
  select g.* into gm from public.games g
  where g.admin_hash = encode(extensions.digest(get_game_tree.admin_key, 'sha256'), 'hex');
  if gm.id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  if gm.drawn_at is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  if gm.tree_cap is null then
    perform public.lock_game(get_game_tree.admin_key);
    select g.* into gm from public.games g where g.id = gm.id;
    if gm.drawn_at is null then
      return jsonb_build_object('error', 'not_drawn');
    end if;
    if gm.tree_cap is null then
      perform public.size_tree(gm.id, get_game_tree.tz);
    end if;
  end if;
  return public.tree_payload(gm.id, null);
end;
$$;

drop function if exists public.hang_decoration(text, text, int);

create or replace function public.hang_decoration(person_key text, kind text, spot int, rot real default 0)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
  today date;
begin
  if hang_decoration.kind is null or hang_decoration.kind not in (
    'red', 'gold', 'blue', 'green', 'pink', 'purple', 'stripe', 'dots', 'light',
    'star', 'bell', 'cane', 'flake', 'heart', 'gift', 'candy', 'lollipop', 'gem',
    'drop', 'icicle', 'snowman', 'ginger', 'cookie', 'donut', 'stocking', 'mitten', 'bow',
    'holly', 'pinecone', 'acorn', 'mushroom', 'moon', 'pickle', 'fir', 'bird',
    'crew', 'triforce', 'mallow', 'caco', 'joker', 'creeper', 'helmet', 'fungus', 'eye',
    'chip', 'isaac', 'badge', 'feather', 'lazy'
  ) then
    raise exception 'invalid kind';
  end if;
  if hang_decoration.rot is null or abs(hang_decoration.rot) > 7 then
    raise exception 'invalid rot';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = hang_decoration.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  if gm.tree_cap is null then
    perform public.size_tree(gid, null);
    select g.* into gm from public.games g where g.id = gid;
  end if;
  today := (public.tree_now() at time zone gm.tz)::date;
  if (select count(*) from public.decorations d where d.game_id = gid and d.person_id = pid and d.day = today) >= 3 then
    return jsonb_build_object('error', 'limit');
  end if;
  if hang_decoration.spot is null or hang_decoration.spot < 0 or hang_decoration.spot >= gm.tree_cap
    or exists (select 1 from public.decorations d where d.game_id = gid and d.spot = hang_decoration.spot) then
    return jsonb_build_object('error', 'taken');
  end if;
  insert into public.decorations (game_id, spot, kind, person_id, day, rot)
  values (gid, hang_decoration.spot, hang_decoration.kind, pid, today, hang_decoration.rot);
  return public.tree_payload(gid, pid);
end;
$$;

drop function if exists public.move_decoration(text, int, int);

create or replace function public.move_decoration(person_key text, from_spot int, to_spot int, rot real default null)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
  today date;
begin
  if abs(coalesce(move_decoration.rot, 0)) > 7 then
    raise exception 'invalid rot';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = move_decoration.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null or gm.tree_cap is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  today := (public.tree_now() at time zone gm.tz)::date;
  if not exists (
    select 1 from public.decorations d
    where d.game_id = gid and d.spot = move_decoration.from_spot and d.person_id = pid and d.day = today) then
    return jsonb_build_object('error', 'not_yours');
  end if;
  if move_decoration.to_spot is null or move_decoration.to_spot < 0 or move_decoration.to_spot >= gm.tree_cap
    or (move_decoration.to_spot <> move_decoration.from_spot
      and exists (select 1 from public.decorations d where d.game_id = gid and d.spot = move_decoration.to_spot)) then
    return jsonb_build_object('error', 'taken');
  end if;
  update public.decorations d set spot = move_decoration.to_spot, rot = coalesce(move_decoration.rot, d.rot)
  where d.game_id = gid and d.spot = move_decoration.from_spot;
  return public.tree_payload(gid, pid);
end;
$$;

create or replace function public.remove_decoration(person_key text, spot int)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
  today date;
begin
  select p.id, p.game_id into pid, gid from public.people p where p.key = remove_decoration.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null or gm.tree_cap is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  today := (public.tree_now() at time zone gm.tz)::date;
  delete from public.decorations d
  where d.game_id = gid and d.spot = remove_decoration.spot and d.person_id = pid and d.day = today;
  if not found then
    return jsonb_build_object('error', 'not_yours');
  end if;
  return public.tree_payload(gid, pid);
end;
$$;

drop function if exists public.leave_present(text, int, int);
drop function if exists public.leave_present(text, int, int, real, real, real);

create or replace function public.leave_present(person_key text, paper int, ribbon int, x real default null, z real default null, ry real default null, neg boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
begin
  if leave_present.paper is null or leave_present.paper < 0 or leave_present.paper > 44
    or leave_present.ribbon is null or leave_present.ribbon < 0 or leave_present.ribbon > 6 then
    raise exception 'invalid wrap';
  end if;
  if (leave_present.x is null) <> (leave_present.z is null)
    or abs(coalesce(leave_present.x, 0)) > 12 or abs(coalesce(leave_present.z, 0)) > 12 or abs(coalesce(leave_present.ry, 0)) > 100 then
    raise exception 'invalid spot';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = leave_present.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null or gm.tree_cap is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  if exists (select 1 from public.presents pr where pr.person_id = pid) then
    return jsonb_build_object('error', 'exists');
  end if;
  insert into public.presents (person_id, game_id, paper, ribbon, x, z, ry, neg)
  values (pid, gid, leave_present.paper, leave_present.ribbon, leave_present.x, leave_present.z, leave_present.ry, coalesce(leave_present.neg, false));
  perform public.maybe_star(gid);
  return public.tree_payload(gid, pid);
end;
$$;

create or replace function public.move_present(person_key text, x real, z real, ry real)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
begin
  if move_present.x is null or move_present.z is null
    or abs(move_present.x) > 12 or abs(move_present.z) > 12 or abs(coalesce(move_present.ry, 0)) > 100 then
    raise exception 'invalid spot';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = move_present.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null or gm.tree_cap is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  update public.presents pr
  set x = move_present.x, z = move_present.z, ry = move_present.ry, moved_at = now()
  where pr.person_id = pid;
  if not found then
    return jsonb_build_object('error', 'no_present');
  end if;
  return public.tree_payload(gid, pid);
end;
$$;

create or replace function public.rewrap_present(person_key text, paper int, ribbon int, neg boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  gm public.games;
begin
  if rewrap_present.paper is null or rewrap_present.paper < 0 or rewrap_present.paper > 44
    or rewrap_present.ribbon is null or rewrap_present.ribbon < 0 or rewrap_present.ribbon > 6 then
    raise exception 'invalid wrap';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = rewrap_present.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select g.* into gm from public.games g where g.id = gid for update;
  if gm.drawn_at is null or gm.tree_cap is null then
    return jsonb_build_object('error', 'not_drawn');
  end if;
  update public.presents pr
  set paper = rewrap_present.paper, ribbon = rewrap_present.ribbon, neg = coalesce(rewrap_present.neg, false)
  where pr.person_id = pid;
  if not found then
    return jsonb_build_object('error', 'no_present');
  end if;
  return public.tree_payload(gid, pid);
end;
$$;

create table if not exists public.push_subs (
  person_id uuid not null references public.people on delete cascade,
  endpoint text not null,
  p256dh text not null,
  auth text not null,
  tz text not null,
  texts jsonb not null,
  prefs jsonb not null,
  created_at timestamptz not null default public.tree_now(),
  seen_at timestamptz,
  primary key (person_id, endpoint)
);
create index if not exists push_subs_endpoint on public.push_subs (endpoint);

create table if not exists public.push_outbox (
  person_id uuid primary key references public.people on delete cascade,
  due timestamptz not null,
  first_at timestamptz not null
);

create table if not exists public.push_log (
  person_id uuid not null references public.people on delete cascade,
  endpoint text not null,
  kind text not null,
  day date not null,
  primary key (person_id, endpoint, kind, day)
);

create table if not exists public.push_queue (
  id bigint generated always as identity primary key,
  endpoint text not null,
  p256dh text not null,
  auth text not null,
  topic text not null,
  payload jsonb not null,
  created_at timestamptz not null default public.tree_now()
);

alter table public.push_subs enable row level security;
alter table public.push_outbox enable row level security;
alter table public.push_log enable row level security;
alter table public.push_queue enable row level security;
revoke all on public.push_subs from anon, authenticated;
revoke all on public.push_outbox from anon, authenticated;
revoke all on public.push_log from anon, authenticated;
revoke all on public.push_queue from anon, authenticated;

create or replace function public.push_ok_texts(t jsonb)
returns boolean
language sql
immutable
as $$
  select case when jsonb_typeof(push_ok_texts.t) = 'object' then
    (select array_agg(k order by k collate "C") from jsonb_object_keys(push_ok_texts.t) k)
      = array['app', 'day', 'eve', 'gift2', 'gift7', 'tree', 'wish']
    and not exists (
      select 1 from jsonb_each(push_ok_texts.t) e
      where jsonb_typeof(e.value) <> 'string' or char_length(e.value #>> '{}') not between 1 and 160)
  else false end;
$$;

create or replace function public.push_ok_prefs(p jsonb)
returns boolean
language sql
immutable
as $$
  select case when jsonb_typeof(push_ok_prefs.p) = 'object' then
    (select array_agg(k order by k collate "C") from jsonb_object_keys(push_ok_prefs.p) k)
      = array['date', 'gift', 'tree', 'wish']
    and not exists (select 1 from jsonb_each(push_ok_prefs.p) e where jsonb_typeof(e.value) <> 'boolean')
  else false end;
$$;

create or replace function public.push_when(date text, tz text)
returns timestamptz
language plpgsql
stable
as $$
begin
  if push_when.date is null or push_when.tz is null or push_when.date !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' then
    return null;
  end if;
  return push_when.date::timestamp at time zone push_when.tz;
exception when others then
  return null;
end;
$$;

create or replace function public.push_secret_ok(secret text)
returns boolean
language sql
stable
as $$
  select push_secret_ok.secret is not null and exists (
    select 1 from vault.decrypted_secrets s
    where s.name = 'push_secret' and s.decrypted_secret = push_secret_ok.secret);
$$;

create or replace function public.push_subscribe(person_key text, sub jsonb, tz text, texts jsonb, prefs jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  ep text;
  pk text;
  au text;
begin
  if jsonb_typeof(push_subscribe.sub) is distinct from 'object'
    or jsonb_typeof(push_subscribe.sub->'endpoint') is distinct from 'string'
    or jsonb_typeof(push_subscribe.sub->'keys'->'p256dh') is distinct from 'string'
    or jsonb_typeof(push_subscribe.sub->'keys'->'auth') is distinct from 'string' then
    raise exception 'invalid subscription';
  end if;
  ep := push_subscribe.sub->>'endpoint';
  pk := push_subscribe.sub#>>'{keys,p256dh}';
  au := push_subscribe.sub#>>'{keys,auth}';
  if ep not like 'https://%' or char_length(ep) > 1000
    or char_length(pk) not between 1 and 200 or char_length(au) not between 1 and 100 then
    raise exception 'invalid subscription';
  end if;
  if not public.push_ok_texts(push_subscribe.texts) then
    raise exception 'invalid texts';
  end if;
  if not public.push_ok_prefs(push_subscribe.prefs) then
    raise exception 'invalid prefs';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = push_subscribe.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform 1 from public.games g where g.id = gid for update;
  if not exists (select 1 from public.push_subs s where s.person_id = pid and s.endpoint = ep)
    and (select count(*) from public.push_subs s where s.person_id = pid) >= 5 then
    return jsonb_build_object('error', 'full');
  end if;
  insert into public.push_subs (person_id, endpoint, p256dh, auth, tz, texts, prefs, seen_at)
  values (pid, ep, pk, au,
    case when public.valid_tz(push_subscribe.tz) then push_subscribe.tz else 'UTC' end,
    push_subscribe.texts, push_subscribe.prefs, public.tree_now())
  on conflict (person_id, endpoint) do update set
    p256dh = excluded.p256dh,
    auth = excluded.auth,
    tz = excluded.tz,
    texts = excluded.texts,
    prefs = excluded.prefs,
    seen_at = excluded.seen_at;
  return jsonb_build_object('ok', true, 'prefs', push_subscribe.prefs);
end;
$$;

create or replace function public.push_sync(person_key text, endpoint text, tz text, texts jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
  pf jsonb;
begin
  if not public.push_ok_texts(push_sync.texts) then
    raise exception 'invalid texts';
  end if;
  select p.id, p.game_id into pid, gid from public.people p where p.key = push_sync.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform 1 from public.games g where g.id = gid for update;
  update public.push_subs s set
    tz = case when public.valid_tz(push_sync.tz) then push_sync.tz else 'UTC' end,
    texts = push_sync.texts,
    seen_at = public.tree_now()
  where s.person_id = pid and s.endpoint = push_sync.endpoint
  returning s.prefs into pf;
  if pf is null then
    return jsonb_build_object('on', false);
  end if;
  return jsonb_build_object('on', true, 'prefs', pf);
end;
$$;

create or replace function public.push_unsubscribe(person_key text, endpoint text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  pid uuid;
  gid uuid;
begin
  select p.id, p.game_id into pid, gid from public.people p where p.key = push_unsubscribe.person_key;
  if pid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform 1 from public.games g where g.id = gid for update;
  delete from public.push_subs s where s.person_id = pid and s.endpoint = push_unsubscribe.endpoint;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.push_take(secret text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  res jsonb;
begin
  if not public.push_secret_ok(push_take.secret) then
    return jsonb_build_object('error', 'denied');
  end if;
  with t as (
    delete from public.push_queue q
    where q.id in (select q2.id from public.push_queue q2 order by q2.id limit 500 for update skip locked)
    returning q.*
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'endpoint', t.endpoint, 'p256dh', t.p256dh, 'auth', t.auth, 'topic', t.topic, 'payload', t.payload
  ) order by t.id), '[]'::jsonb) into res
  from t;
  return res;
end;
$$;

create or replace function public.push_drop(secret text, endpoints jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if not public.push_secret_ok(push_drop.secret) then
    return jsonb_build_object('error', 'denied');
  end if;
  if jsonb_typeof(push_drop.endpoints) is distinct from 'array' then
    raise exception 'invalid endpoints';
  end if;
  delete from public.push_subs s
  where s.endpoint in (select jsonb_array_elements_text(push_drop.endpoints));
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.push_tick()
returns void
language plpgsql
set search_path = public, extensions
as $$
declare
  nw timestamptz := public.tree_now();
begin
  delete from public.push_queue q where q.created_at < nw - interval '6 hours';
  delete from public.push_log l where l.day < (nw at time zone 'UTC')::date - 60;

  with due as (
    delete from public.push_outbox o where o.due <= nw returning o.person_id, o.due
  )
  insert into public.push_queue (endpoint, p256dh, auth, topic, payload)
  select s.endpoint, s.p256dh, s.auth, 'wish' || gv.seq,
    jsonb_build_object(
      'title', coalesce(nullif(g.name, ''), s.texts->>'app') || ' 🎁',
      'body', s.texts->>'wish',
      'url', '#u=' || gv.key,
      'tag', 'wish-' || gv.seq)
  from due
  join public.people ow on ow.id = due.person_id
  join public.games g on g.id = ow.game_id and g.drawn_at is not null
  join public.people gv on gv.recipient_id = ow.id and gv.game_id = g.id
  join public.push_subs s on s.person_id = gv.id and s.prefs->>'wish' = 'true'
  order by due.due, s.endpoint;

  with base as (
    select s.person_id, s.endpoint, s.p256dh, s.auth, s.tz, s.texts, s.prefs,
      p.key as pkey, p.seq as pseq, g.name as gname, g.drawn_at, g.reveal_at,
      coalesce(g.tz, s.tz) as gtz,
      nw at time zone s.tz as ln,
      public.push_when(g.date, coalesce(g.tz, s.tz)) as ev
    from public.push_subs s
    join public.people p on p.id = s.person_id
    join public.games g on g.id = p.game_id
  ),
  c as (
    select b.*, b.ln::date as ld, b.ln::time as lt,
      (b.ev at time zone b.tz)::date as evd, (b.ev at time zone b.tz)::time as evt
    from base b
  ),
  cand as (
    select c.*, k.kind
    from c
    cross join lateral (values
      ('tree', 'tree', 19), ('gift7', 'gift', 10), ('gift2', 'gift', 10), ('eve', 'date', 19), ('day', 'date', 9)
    ) k(kind, pref, hr)
    where c.prefs->>k.pref = 'true'
      and c.lt >= make_time(k.hr, 0, 0) and c.lt < make_time(k.hr + 3, 0, 0)
      and case k.kind
        when 'tree' then c.drawn_at is not null
          and c.ld > (c.drawn_at at time zone c.tz)::date
          and c.ld <= coalesce(c.evd, (c.reveal_at at time zone c.tz)::date)
          and not exists (
            select 1 from public.decorations d
            where d.person_id = c.person_id and d.day = (nw at time zone c.gtz)::date)
        when 'gift7' then c.drawn_at is not null and c.ev is not null and c.ld = c.evd - 7
          and not exists (select 1 from public.presents pr where pr.person_id = c.person_id)
        when 'gift2' then c.drawn_at is not null and c.ev is not null and c.ld = c.evd - 2
          and not exists (select 1 from public.presents pr where pr.person_id = c.person_id)
        when 'eve' then c.ev is not null and c.ld = c.evd - 1
        when 'day' then c.ev is not null and c.ld = c.evd and c.evt >= time '11:00'
        else false
      end
  ),
  logged as (
    insert into public.push_log (person_id, endpoint, kind, day)
    select cand.person_id, cand.endpoint, cand.kind, cand.ld from cand
    on conflict do nothing
    returning push_log.person_id, push_log.endpoint, push_log.kind
  )
  insert into public.push_queue (endpoint, p256dh, auth, topic, payload)
  select cand.endpoint, cand.p256dh, cand.auth, cand.kind || cand.pseq,
    jsonb_build_object(
      'title', coalesce(nullif(cand.gname, ''), cand.texts->>'app') || ' 🎁',
      'body', cand.texts->>cand.kind,
      'url', '#u=' || cand.pkey || case when cand.kind in ('tree', 'gift7', 'gift2') then '&v=tree' else '' end,
      'tag', cand.kind || '-' || cand.pseq)
  from cand
  join logged on logged.person_id = cand.person_id and logged.endpoint = cand.endpoint and logged.kind = cand.kind
  order by cand.person_id, cand.endpoint, cand.kind;

  if exists (select 1 from public.push_queue) then
    perform net.http_post(
      url := 'https://fonjfgmtmyqekczyhnkp.supabase.co/functions/v1/push',
      body := '{}'::jsonb
    );
  end if;
end;
$$;

drop function if exists public.schedule_reveal(text, text, text);
drop function if exists public.confirm_reveal(text);
drop function if exists public.start_reveal(text);

revoke execute on function public.new_key() from public, anon, authenticated;
revoke execute on function public.trim_name(text) from public, anon, authenticated;
revoke execute on function public.check_details(jsonb, text) from public, anon, authenticated;
revoke execute on function public.lock_game(text) from public, anon, authenticated;
revoke execute on function public.clear_draw(uuid) from public, anon, authenticated;
revoke execute on function public.is_drawn(uuid) from public, anon, authenticated;
revoke execute on function public.game_payload(uuid) from public, anon, authenticated;
revoke execute on function public.tree_now() from public, anon, authenticated;
revoke execute on function public.valid_tz(text) from public, anon, authenticated;
revoke execute on function public.star_info(uuid) from public, anon, authenticated;
revoke execute on function public.maybe_star(uuid) from public, anon, authenticated;
revoke execute on function public.size_tree(uuid, text) from public, anon, authenticated;
revoke execute on function public.tree_payload(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.push_ok_texts(jsonb) from public, anon, authenticated;
revoke execute on function public.push_ok_prefs(jsonb) from public, anon, authenticated;
revoke execute on function public.push_when(text, text) from public, anon, authenticated;
revoke execute on function public.push_secret_ok(text) from public, anon, authenticated;
revoke execute on function public.push_tick() from public, anon, authenticated;

revoke execute on function public.create_game(text, jsonb, text) from public;
revoke execute on function public.get_game(text) from public;
revoke execute on function public.update_game(text, jsonb, text) from public;
revoke execute on function public.add_people(text, jsonb, boolean) from public;
revoke execute on function public.remove_person(text, uuid, boolean) from public;
revoke execute on function public.set_note(text, uuid, text) from public;
revoke execute on function public.add_rule(text, uuid, uuid, boolean) from public;
revoke execute on function public.remove_rule(text, uuid, uuid, boolean) from public;
revoke execute on function public.cancel_draw(text) from public;
revoke execute on function public.mark_sent(text, uuid) from public;
revoke execute on function public.delete_game(text) from public;
revoke execute on function public.get_join(text) from public;
revoke execute on function public.join_game(text, text) from public;
revoke execute on function public.get_me(text) from public;
revoke execute on function public.mark_opened(text) from public;
revoke execute on function public.get_tree(text, text) from public;
revoke execute on function public.get_game_tree(text, text) from public;
revoke execute on function public.hang_decoration(text, text, int, real) from public;
revoke execute on function public.move_decoration(text, int, int, real) from public;
revoke execute on function public.remove_decoration(text, int) from public;
revoke execute on function public.leave_present(text, int, int, real, real, real, boolean) from public;
revoke execute on function public.move_present(text, real, real, real) from public;
revoke execute on function public.rewrap_present(text, int, int, boolean) from public;
revoke execute on function public.push_subscribe(text, jsonb, text, jsonb, jsonb) from public;
revoke execute on function public.push_sync(text, text, text, jsonb) from public;
revoke execute on function public.push_unsubscribe(text, text) from public;
revoke execute on function public.push_take(text) from public;
revoke execute on function public.push_drop(text, jsonb) from public;

grant execute on function public.create_game(text, jsonb, text) to anon, authenticated;
grant execute on function public.get_game(text) to anon, authenticated;
grant execute on function public.update_game(text, jsonb, text) to anon, authenticated;
grant execute on function public.add_people(text, jsonb, boolean) to anon, authenticated;
grant execute on function public.remove_person(text, uuid, boolean) to anon, authenticated;
grant execute on function public.set_note(text, uuid, text) to anon, authenticated;
grant execute on function public.add_rule(text, uuid, uuid, boolean) to anon, authenticated;
grant execute on function public.remove_rule(text, uuid, uuid, boolean) to anon, authenticated;
grant execute on function public.cancel_draw(text) to anon, authenticated;
grant execute on function public.mark_sent(text, uuid) to anon, authenticated;
grant execute on function public.delete_game(text) to anon, authenticated;
grant execute on function public.get_join(text) to anon, authenticated;
grant execute on function public.join_game(text, text) to anon, authenticated;
grant execute on function public.get_me(text) to anon, authenticated;
grant execute on function public.mark_opened(text) to anon, authenticated;
grant execute on function public.get_tree(text, text) to anon, authenticated;
grant execute on function public.get_game_tree(text, text) to anon, authenticated;
grant execute on function public.hang_decoration(text, text, int, real) to anon, authenticated;
grant execute on function public.move_decoration(text, int, int, real) to anon, authenticated;
grant execute on function public.remove_decoration(text, int) to anon, authenticated;
grant execute on function public.leave_present(text, int, int, real, real, real, boolean) to anon, authenticated;
grant execute on function public.move_present(text, real, real, real) to anon, authenticated;
grant execute on function public.rewrap_present(text, int, int, boolean) to anon, authenticated;
grant execute on function public.push_subscribe(text, jsonb, text, jsonb, jsonb) to anon, authenticated;
grant execute on function public.push_sync(text, text, text, jsonb) to anon, authenticated;
grant execute on function public.push_unsubscribe(text, text) to anon, authenticated;
grant execute on function public.push_take(text) to anon, authenticated;
grant execute on function public.push_drop(text, jsonb) to anon, authenticated;

drop function if exists public.draw_names(text);

create or replace function public.draw_names(admin_key text, tz text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  gid uuid := public.lock_game(draw_names.admin_key);
  ids uuid[];
  n int;
  allowed boolean[];
  match_g int[];
  match_r int[];
  seen_r boolean[];
  prev int[];
  queue int[];
  qh int;
  givers int[];
  perm int[];
  picked int[];
  g int;
  x int;
  y int;
  r int;
  k int;
  off int;
  cur int;
  nxt int;
  i int;
  j int;
  tmp int;
  tries int;
  found boolean;
  ok boolean;
  deadline timestamptz := clock_timestamp() + interval '800 milliseconds';
  rr record;
begin
  if gid is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  select array_agg(p.id order by p.seq) into ids from public.people p where p.game_id = gid;
  n := coalesce(cardinality(ids), 0);
  if n < 3 then
    return jsonb_build_object('error', 'too_few');
  end if;

  allowed := array_fill(true, array[n * n]);
  for g in 1..n loop
    allowed[(g - 1) * n + g] := false;
  end loop;
  for rr in
    select array_position(ids, r2.a) as ia, array_position(ids, r2.b) as ib
    from public.rules r2 where r2.game_id = gid
  loop
    allowed[(rr.ia - 1) * n + rr.ib] := false;
    allowed[(rr.ib - 1) * n + rr.ia] := false;
  end loop;

  givers := array(select s from generate_series(1, n) s);
  for i in reverse n..2 loop
    j := 1 + floor(random() * i)::int;
    tmp := givers[i]; givers[i] := givers[j]; givers[j] := tmp;
  end loop;
  match_g := array_fill(0, array[n]);
  match_r := array_fill(0, array[n]);
  foreach g in array givers loop
    seen_r := array_fill(false, array[n]);
    prev := array_fill(0, array[n]);
    queue := array[g];
    qh := 1;
    found := false;
    while qh <= cardinality(queue) and not found loop
      x := queue[qh];
      qh := qh + 1;
      off := floor(random() * n)::int;
      for k in 0..n - 1 loop
        r := (off + k) % n + 1;
        if allowed[(x - 1) * n + r] and not seen_r[r] then
          seen_r[r] := true;
          prev[r] := x;
          if match_r[r] = 0 then
            cur := r;
            loop
              y := prev[cur];
              nxt := match_g[y];
              match_g[y] := cur;
              match_r[cur] := y;
              exit when y = g;
              cur := nxt;
            end loop;
            found := true;
            exit;
          end if;
          queue := queue || match_r[r];
        end if;
      end loop;
    end loop;
    if not found then
      return jsonb_build_object('error', 'infeasible');
    end if;
  end loop;

  tries := greatest(500, floor(300000 / n)::int);
  perm := array(select s from generate_series(1, n) s);
  for k in 1..tries loop
    ok := true;
    for i in reverse n..2 loop
      j := 1 + floor(random() * i)::int;
      tmp := perm[i]; perm[i] := perm[j]; perm[j] := tmp;
      if not allowed[(i - 1) * n + perm[i]] then
        ok := false;
        exit;
      end if;
    end loop;
    if ok and allowed[perm[1]] then
      picked := perm;
      exit;
    end if;
    exit when clock_timestamp() > deadline;
  end loop;
  if picked is null then
    picked := match_g;
  end if;

  update public.people p
  set recipient_id = ids[m.r], opened_at = null
  from unnest(picked) with ordinality as m(r, i)
  where p.id = ids[m.i];
  perform public.size_tree(gid, draw_names.tz);
  update public.games g2 set drawn_at = now() where g2.id = gid;
  perform public.maybe_star(gid);
  return public.game_payload(gid);
end;
$$;

revoke execute on function public.draw_names(text, text) from public;
grant execute on function public.draw_names(text, text) to anon, authenticated;

select cron.schedule('push-tick', '*/5 * * * *', 'select public.push_tick()');
