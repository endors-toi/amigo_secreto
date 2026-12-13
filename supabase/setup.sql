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
