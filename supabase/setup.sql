create extension if not exists pgcrypto with schema extensions;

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
begin
  if secret is null or length(secret) < 16 or length(secret) > 64 then
    raise exception 'invalid secret';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) > 10 or length(items::text) > 8000 then
    raise exception 'invalid items';
  end if;
  insert into public.wishlists (id, items, updated_at)
  values (encode(extensions.digest(secret, 'sha256'), 'hex'), items, now())
  on conflict (id) do update set items = excluded.items, updated_at = now();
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

create or replace function public.clear_draw(gid uuid)
returns void
language sql
volatile
as $$
  update public.people p set recipient_id = null, opened_at = null where p.game_id = clear_draw.gid;
  update public.games g set drawn_at = null where g.id = clear_draw.gid;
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
      where r.game_id = g.id), '[]'::jsonb)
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

revoke execute on function public.new_key() from public, anon, authenticated;
revoke execute on function public.trim_name(text) from public, anon, authenticated;
revoke execute on function public.check_details(jsonb, text) from public, anon, authenticated;
revoke execute on function public.lock_game(text) from public, anon, authenticated;
revoke execute on function public.clear_draw(uuid) from public, anon, authenticated;
revoke execute on function public.is_drawn(uuid) from public, anon, authenticated;
revoke execute on function public.game_payload(uuid) from public, anon, authenticated;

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

create or replace function public.draw_names(admin_key text)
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
  update public.games g2 set drawn_at = now() where g2.id = gid;
  return public.game_payload(gid);
end;
$$;

revoke execute on function public.draw_names(text) from public;
grant execute on function public.draw_names(text) to anon, authenticated;
