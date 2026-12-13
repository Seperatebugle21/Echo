-- ============================================================
-- Echo Online: accounts, friends, activity, shared playlists,
-- live listening rooms, leaderboard, stats and daily discovery.
--
-- Run this once in Supabase → SQL Editor → New query → Run.
-- Running it again is safe: it only adds what is missing and
-- replaces the functions and policies.
-- ============================================================

create extension if not exists pgcrypto;

-- MARK: Tables

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_.]{3,20}$'),
  display_name text not null default '',
  bio text not null default '' check (char_length(bio) <= 160),
  avatar_color int not null default 0,
  -- Up to 5 songs on the profile: [{ "t": title, "a": artist, "l": album, "y": youtubeID }]
  pinned jsonb not null default '[]'::jsonb,
  share_activity boolean not null default true,
  last_seen timestamptz not null default now(),
  created_at timestamptz not null default now()
);

-- What someone is playing right now (only friends can read it).
create table if not exists public.activity (
  user_id uuid primary key references public.profiles on delete cascade,
  track jsonb,
  playing boolean not null default false,
  updated_at timestamptz not null default now()
);

create table if not exists public.friendships (
  user_a uuid not null references public.profiles on delete cascade,
  user_b uuid not null references public.profiles on delete cascade,
  requested_by uuid not null,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  primary key (user_a, user_b),
  check (user_a < user_b)
);

create table if not exists public.listens (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles on delete cascade,
  title text not null,
  artist text not null,
  album text,
  genre text,
  seconds int not null default 0,
  yt text,
  played_at timestamptz not null default now()
);
create index if not exists listens_user_time on public.listens (user_id, played_at desc);

create table if not exists public.shared_playlists (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references public.profiles on delete cascade,
  name text not null check (char_length(name) between 1 and 100),
  description text not null default '',
  invite_code text unique not null default upper(substr(md5(random()::text), 1, 8)),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.shared_playlist_members (
  playlist_id uuid not null references public.shared_playlists on delete cascade,
  user_id uuid not null references public.profiles on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (playlist_id, user_id)
);

create table if not exists public.shared_playlist_tracks (
  id uuid primary key default gen_random_uuid(),
  playlist_id uuid not null references public.shared_playlists on delete cascade,
  position double precision not null default extract(epoch from now()),
  title text not null,
  artist text not null,
  album text,
  seconds int,
  yt text,
  added_by uuid default auth.uid() references public.profiles on delete set null,
  added_at timestamptz not null default now()
);
create index if not exists shared_tracks_playlist on public.shared_playlist_tracks (playlist_id, position);

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  host uuid not null default auth.uid() references public.profiles on delete cascade,
  name text not null default '',
  code text unique not null default lpad((floor(random() * 1000000))::int::text, 6, '0'),
  -- { "t", "a", "l", "d" (seconds), "y" }
  track jsonb,
  playing boolean not null default false,
  -- Seconds into the track at updated_at.
  position double precision not null default 0,
  queue jsonb not null default '[]'::jsonb,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.room_members (
  room_id uuid not null references public.rooms on delete cascade,
  user_id uuid not null references public.profiles on delete cascade,
  last_seen timestamptz not null default now(),
  primary key (room_id, user_id)
);

create table if not exists public.room_messages (
  id bigint generated always as identity primary key,
  room_id uuid not null references public.rooms on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists room_messages_room on public.room_messages (room_id, id desc);

-- Profile photos, playlist covers and the room's permissions (added later: safe to run again).
alter table public.profiles add column if not exists avatar_url text;
alter table public.shared_playlists add column if not exists cover_url text;
-- When on, everyone in the room may play, pause, skip and seek for the host.
alter table public.rooms add column if not exists members_control boolean not null default false;

-- Play, pause, skip and seek from listeners; the host's Echo carries them out.
create table if not exists public.room_commands (
  id bigint generated always as identity primary key,
  room_id uuid not null references public.rooms on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles on delete cascade,
  action text not null check (action in ('play', 'pause', 'next', 'previous', 'seek')),
  value double precision,
  created_at timestamptz not null default now()
);
create index if not exists room_commands_room on public.room_commands (room_id, id desc);

-- Songs, albums and playlists friends send each other, to download from the inbox.
create table if not exists public.inbox (
  id bigint generated always as identity primary key,
  sender uuid not null default auth.uid() references public.profiles on delete cascade,
  recipient uuid not null references public.profiles on delete cascade,
  kind text not null check (kind in ('song', 'album', 'playlist', 'artist')),
  title text not null check (char_length(title) between 1 and 200),
  subtitle text,
  tracks jsonb not null default '[]'::jsonb check (jsonb_typeof(tracks) = 'array' and jsonb_array_length(tracks) <= 500),
  message text check (char_length(message) <= 300),
  seen boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists inbox_recipient on public.inbox (recipient, id desc);

-- Your own playlists on all your devices (Echo Online → Playlists on all devices; off by default).
-- One row per playlist with its songs in order: [{ "t": title, "a": artist, "l": album, "d": seconds }].
-- Every device of the account keeps its playlists in step with these rows; songs a device
-- does not have show in the playlist with a download button.
create table if not exists public.account_playlists (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references public.profiles on delete cascade,
  name text not null check (char_length(name) between 1 and 100),
  tracks jsonb not null default '[]'::jsonb check (jsonb_typeof(tracks) = 'array' and jsonb_array_length(tracks) <= 5000),
  -- The device that changed it last, as shown in Echo.
  device text not null default '' check (char_length(device) <= 80),
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists account_playlists_owner on public.account_playlists (owner, created_at);
-- A playlist deleted on one device stays as an empty, deleted row, so the other devices remove it too
-- (a row that is simply missing is put back instead of deleting anything).
alter table public.account_playlists add column if not exists deleted boolean not null default false;

-- MARK: Helpers

create or replace function public.echo_are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from friendships
    where user_a = least(a, b) and user_b = greatest(a, b) and status = 'accepted'
  );
$$;

create or replace function public.echo_is_member(p uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from shared_playlist_members where playlist_id = p and user_id = auth.uid())
      or exists (select 1 from shared_playlists where id = p and owner = auth.uid());
$$;

create or replace function public.echo_in_room(r uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from room_members where room_id = r and user_id = auth.uid())
      or exists (select 1 from rooms where id = r and host = auth.uid());
$$;

-- A profile for every new account. With e-mail the username comes from sign-up;
-- phone, Google and Apple accounts start with a generated one ('user' + the start
-- of the id) that the app asks to change, and take their name from the provider.
create or replace function public.echo_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  wanted text := lower(coalesce(meta ->> 'username', ''));
begin
  if wanted !~ '^[a-z0-9_.]{3,20}$' or exists (select 1 from profiles where username = wanted) then
    wanted := 'user' || substr(replace(new.id::text, '-', ''), 1, 8);
    if exists (select 1 from profiles where username = wanted) then
      wanted := 'user' || substr(replace(new.id::text, '-', ''), 1, 16);
    end if;
    while exists (select 1 from profiles where username = wanted) loop
      wanted := 'user' || substr(md5(random()::text), 1, 16);
    end loop;
  end if;
  insert into profiles (id, username, display_name, avatar_color)
  values (
    new.id,
    wanted,
    left(coalesce(nullif(meta ->> 'display_name', ''), nullif(meta ->> 'full_name', ''), nullif(meta ->> 'name', ''),
                  nullif(meta ->> 'username', ''), ''), 40),
    floor(random() * 8)::int
  )
  on conflict (id) do nothing;
  insert into activity (user_id) values (new.id) on conflict (user_id) do nothing;
  return new;
end $$;

drop trigger if exists echo_on_auth_user on auth.users;
create trigger echo_on_auth_user after insert on auth.users
  for each row execute function public.echo_new_user();

-- The owner of a shared playlist is its first member.
create or replace function public.echo_new_playlist() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into shared_playlist_members (playlist_id, user_id) values (new.id, new.owner) on conflict do nothing;
  return new;
end $$;

drop trigger if exists echo_on_shared_playlist on public.shared_playlists;
create trigger echo_on_shared_playlist after insert on public.shared_playlists
  for each row execute function public.echo_new_playlist();

-- MARK: Row level security

alter table public.profiles enable row level security;
alter table public.activity enable row level security;
alter table public.inbox enable row level security;
alter table public.friendships enable row level security;
alter table public.listens enable row level security;
alter table public.shared_playlists enable row level security;
alter table public.shared_playlist_members enable row level security;
alter table public.shared_playlist_tracks enable row level security;
alter table public.rooms enable row level security;
alter table public.room_commands enable row level security;
alter table public.room_members enable row level security;
alter table public.room_messages enable row level security;
alter table public.account_playlists enable row level security;

drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select to authenticated using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "activity read" on public.activity;
create policy "activity read" on public.activity for select to authenticated
  using (user_id = auth.uid() or (echo_are_friends(user_id, auth.uid())
    and (select share_activity from profiles where id = user_id)));
drop policy if exists "activity write" on public.activity;
create policy "activity write" on public.activity for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "activity update" on public.activity;
create policy "activity update" on public.activity for update to authenticated using (user_id = auth.uid());

drop policy if exists "friendships read" on public.friendships;
create policy "friendships read" on public.friendships for select to authenticated using (auth.uid() in (user_a, user_b));
drop policy if exists "friendships delete" on public.friendships;
create policy "friendships delete" on public.friendships for delete to authenticated using (auth.uid() in (user_a, user_b));

drop policy if exists "listens read" on public.listens;
create policy "listens read" on public.listens for select to authenticated
  using (user_id = auth.uid() or echo_are_friends(user_id, auth.uid()));
drop policy if exists "listens insert" on public.listens;
create policy "listens insert" on public.listens for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "listens delete" on public.listens;
create policy "listens delete" on public.listens for delete to authenticated using (user_id = auth.uid());

drop policy if exists "playlists read" on public.shared_playlists;
create policy "playlists read" on public.shared_playlists for select to authenticated using (owner = auth.uid() or echo_is_member(id));
drop policy if exists "playlists insert" on public.shared_playlists;
create policy "playlists insert" on public.shared_playlists for insert to authenticated with check (owner = auth.uid());
drop policy if exists "playlists update" on public.shared_playlists;
create policy "playlists update" on public.shared_playlists for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
drop policy if exists "playlists delete" on public.shared_playlists;
create policy "playlists delete" on public.shared_playlists for delete to authenticated using (owner = auth.uid());

drop policy if exists "members read" on public.shared_playlist_members;
create policy "members read" on public.shared_playlist_members for select to authenticated using (echo_is_member(playlist_id));
drop policy if exists "members add" on public.shared_playlist_members;
create policy "members add" on public.shared_playlist_members for insert to authenticated
  with check (echo_is_member(playlist_id) and (user_id = auth.uid() or echo_are_friends(user_id, auth.uid())));
drop policy if exists "members leave" on public.shared_playlist_members;
create policy "members leave" on public.shared_playlist_members for delete to authenticated
  using (user_id = auth.uid() or exists (select 1 from shared_playlists where id = playlist_id and owner = auth.uid()));

drop policy if exists "tracks all" on public.shared_playlist_tracks;
create policy "tracks all" on public.shared_playlist_tracks for all to authenticated
  using (echo_is_member(playlist_id)) with check (echo_is_member(playlist_id));

drop policy if exists "rooms read" on public.rooms;
create policy "rooms read" on public.rooms for select to authenticated
  using (host = auth.uid() or echo_in_room(id) or echo_are_friends(host, auth.uid()));
drop policy if exists "rooms insert" on public.rooms;
create policy "rooms insert" on public.rooms for insert to authenticated with check (host = auth.uid());
drop policy if exists "rooms update" on public.rooms;
create policy "rooms update" on public.rooms for update to authenticated using (host = auth.uid());
drop policy if exists "rooms delete" on public.rooms;
create policy "rooms delete" on public.rooms for delete to authenticated using (host = auth.uid());

drop policy if exists "room members read" on public.room_members;
create policy "room members read" on public.room_members for select to authenticated using (echo_in_room(room_id));
drop policy if exists "room members update" on public.room_members;
create policy "room members update" on public.room_members for update to authenticated using (user_id = auth.uid());
drop policy if exists "room members leave" on public.room_members;
create policy "room members leave" on public.room_members for delete to authenticated using (user_id = auth.uid());

drop policy if exists "room messages read" on public.room_messages;
create policy "room messages read" on public.room_messages for select to authenticated using (echo_in_room(room_id));
drop policy if exists "room messages write" on public.room_messages;
create policy "room messages write" on public.room_messages for insert to authenticated
  with check (user_id = auth.uid() and echo_in_room(room_id));

drop policy if exists "account playlists own" on public.account_playlists;
create policy "account playlists own" on public.account_playlists for all to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists "inbox read" on public.inbox;
create policy "inbox read" on public.inbox for select to authenticated using (auth.uid() in (sender, recipient));
drop policy if exists "inbox send" on public.inbox;
create policy "inbox send" on public.inbox for insert to authenticated
  with check (sender = auth.uid() and echo_are_friends(sender, recipient));
drop policy if exists "inbox seen" on public.inbox;
create policy "inbox seen" on public.inbox for update to authenticated using (recipient = auth.uid()) with check (recipient = auth.uid());
drop policy if exists "inbox delete" on public.inbox;
create policy "inbox delete" on public.inbox for delete to authenticated using (recipient = auth.uid());

-- MARK: Functions the apps call

create or replace function public.echo_username_available(name text) returns boolean
language sql stable security definer set search_path = public as $$
  select lower(name) ~ '^[a-z0-9_.]{3,20}$' and not exists (select 1 from profiles where username = lower(name));
$$;

create or replace function public.echo_heartbeat() returns timestamptz
language sql security definer set search_path = public as $$
  update profiles set last_seen = now() where id = auth.uid();
  select now();
$$;

drop function if exists public.echo_friends();
create or replace function public.echo_friends()
returns table (id uuid, username text, display_name text, bio text, avatar_color int, pinned jsonb,
               last_seen timestamptz, track jsonb, playing boolean, activity_at timestamptz, since timestamptz, avatar_url text)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name, p.bio, p.avatar_color, p.pinned, p.last_seen,
         case when p.share_activity then a.track end, coalesce(p.share_activity and a.playing, false),
         case when p.share_activity then a.updated_at end, f.created_at, p.avatar_url
  from friendships f
  join profiles p on p.id = case when f.user_a = auth.uid() then f.user_b else f.user_a end
  left join activity a on a.user_id = p.id
  where auth.uid() in (f.user_a, f.user_b) and f.status = 'accepted'
  order by coalesce(a.playing, false) desc, a.updated_at desc nulls last;
$$;

drop function if exists public.echo_friend_requests();
create or replace function public.echo_friend_requests()
returns table (id uuid, username text, display_name text, avatar_color int, incoming boolean, created_at timestamptz, avatar_url text)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name, p.avatar_color, f.requested_by <> auth.uid(), f.created_at, p.avatar_url
  from friendships f
  join profiles p on p.id = case when f.user_a = auth.uid() then f.user_b else f.user_a end
  where auth.uid() in (f.user_a, f.user_b) and f.status = 'pending'
  order by f.created_at desc;
$$;

drop function if exists public.echo_search_users(text);
create or replace function public.echo_search_users(q text)
returns table (id uuid, username text, display_name text, avatar_color int, status text, avatar_url text)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name, p.avatar_color,
         coalesce((select case when f.status = 'accepted' then 'friend'
                               when f.requested_by = auth.uid() then 'sent' else 'received' end
                   from friendships f where f.user_a = least(p.id, auth.uid()) and f.user_b = greatest(p.id, auth.uid())), 'none'),
         p.avatar_url
  from profiles p
  where p.id <> auth.uid() and char_length(q) >= 2
    and (p.username ilike '%' || q || '%' or p.display_name ilike '%' || q || '%')
  order by (p.username = lower(q)) desc, p.username
  limit 25;
$$;

-- Sends a request, or accepts one that is waiting from the other person.
create or replace function public.echo_request_friend(other uuid) returns text
language plpgsql security definer set search_path = public as $$
declare
  existing friendships;
begin
  if other = auth.uid() or other is null then return 'invalid'; end if;
  select * into existing from friendships where user_a = least(other, auth.uid()) and user_b = greatest(other, auth.uid());
  if found then
    if existing.status = 'pending' and existing.requested_by <> auth.uid() then
      update friendships set status = 'accepted' where user_a = existing.user_a and user_b = existing.user_b;
      return 'friend';
    end if;
    return case when existing.status = 'accepted' then 'friend' else 'sent' end;
  end if;
  insert into friendships (user_a, user_b, requested_by) values (least(other, auth.uid()), greatest(other, auth.uid()), auth.uid());
  return 'sent';
end $$;

create or replace function public.echo_respond_friend(other uuid, accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if accept then
    update friendships set status = 'accepted'
    where user_a = least(other, auth.uid()) and user_b = greatest(other, auth.uid()) and requested_by <> auth.uid();
  else
    delete from friendships where user_a = least(other, auth.uid()) and user_b = greatest(other, auth.uid());
  end if;
end $$;

-- Listening totals of you and your friends over the last `days` days.
drop function if exists public.echo_leaderboard(int);
create or replace function public.echo_leaderboard(days int default 7)
returns table (id uuid, username text, display_name text, avatar_color int, listens bigint, seconds bigint, top_artist text, me boolean, avatar_url text)
language sql stable security definer set search_path = public as $$
  with people as (
    select auth.uid() as uid
    union
    select case when f.user_a = auth.uid() then f.user_b else f.user_a end
    from friendships f where auth.uid() in (f.user_a, f.user_b) and f.status = 'accepted'
  )
  select p.id, p.username, p.display_name, p.avatar_color,
         count(l.id), coalesce(sum(l.seconds), 0),
         (select l2.artist from listens l2 where l2.user_id = p.id and l2.played_at > now() - make_interval(days => days)
          group by l2.artist order by count(*) desc limit 1),
         p.id = auth.uid(), p.avatar_url
  from people
  join profiles p on p.id = people.uid
  left join listens l on l.user_id = p.id and l.played_at > now() - make_interval(days => days)
  group by p.id
  order by count(l.id) desc, p.username;
$$;

-- Stats of yourself or a friend.
create or replace function public.echo_stats(person uuid, days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  since timestamptz := now() - make_interval(days => days);
begin
  if person <> auth.uid() and not echo_are_friends(person, auth.uid()) then return null; end if;
  return jsonb_build_object(
    'listens', (select count(*) from listens where user_id = person and played_at > since),
    'seconds', (select coalesce(sum(seconds), 0) from listens where user_id = person and played_at > since),
    'artists', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select artist as a, count(*) as n from listens where user_id = person and played_at > since
        group by artist order by count(*) desc limit 10) x),
    'songs', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select title as t, artist as a, max(album) as l, max(yt) as y, count(*) as n from listens
        where user_id = person and played_at > since
        group by title, artist order by count(*) desc limit 10) x),
    'genres', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select genre as g, count(*) as n from listens where user_id = person and played_at > since and coalesce(genre, '') <> ''
        group by genre order by count(*) desc limit 5) x),
    'days', (select coalesce(jsonb_agg(x order by x.d), '[]'::jsonb) from (
        select to_char(date_trunc('day', played_at), 'YYYY-MM-DD') as d, count(*) as n from listens
        where user_id = person and played_at > now() - interval '14 days'
        group by 1) x),
    'recent', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select title as t, artist as a, album as l, yt as y, played_at as at from listens
        where user_id = person order by played_at desc limit 15) x)
  );
end $$;

-- Songs your friends played this week, freshly mixed every day.
create or replace function public.echo_daily_discovery(max_count int default 40)
returns table (title text, artist text, album text, yt text, friends text[], plays bigint)
language sql stable security definer set search_path = public as $$
  with friends as (
    select case when f.user_a = auth.uid() then f.user_b else f.user_a end as uid
    from friendships f where auth.uid() in (f.user_a, f.user_b) and f.status = 'accepted'
  ),
  heard as (
    select lower(title) as t, lower(artist) as a from listens where user_id = auth.uid() and played_at > now() - interval '60 days'
  )
  select min(l.title), min(l.artist), max(l.album), max(l.yt),
         array_agg(distinct coalesce(nullif(p.display_name, ''), p.username)), count(*)
  from listens l
  join friends on friends.uid = l.user_id
  join profiles p on p.id = l.user_id
  where l.played_at > now() - interval '7 days'
    and not exists (select 1 from heard h where h.t = lower(l.title) and h.a = lower(l.artist))
  group by lower(l.title), lower(l.artist)
  order by count(distinct l.user_id) desc, md5(current_date::text || lower(min(l.title)))
  limit max_count;
$$;

create or replace function public.echo_join_playlist(invite text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  pid uuid;
begin
  select id into pid from shared_playlists where invite_code = upper(trim(invite));
  if pid is null then return null; end if;
  insert into shared_playlist_members (playlist_id, user_id) values (pid, auth.uid()) on conflict do nothing;
  return pid;
end $$;

drop function if exists public.echo_shared_playlists();
create or replace function public.echo_shared_playlists()
returns table (id uuid, owner uuid, owner_name text, name text, description text, invite_code text,
               updated_at timestamptz, tracks bigint, members jsonb, cover_url text)
language sql stable security definer set search_path = public as $$
  select s.id, s.owner, coalesce(nullif(o.display_name, ''), o.username), s.name, s.description, s.invite_code, s.updated_at,
         (select count(*) from shared_playlist_tracks t where t.playlist_id = s.id),
         (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'username', p.username, 'display_name', p.display_name, 'avatar_color', p.avatar_color, 'avatar_url', p.avatar_url)), '[]'::jsonb)
          from shared_playlist_members m join profiles p on p.id = m.user_id where m.playlist_id = s.id),
         s.cover_url
  from shared_playlists s
  join profiles o on o.id = s.owner
  where echo_is_member(s.id)
  order by s.updated_at desc;
$$;

create or replace function public.echo_touch_playlist() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update shared_playlists set updated_at = now() where id = coalesce(new.playlist_id, old.playlist_id);
  return null;
end $$;

drop trigger if exists echo_on_shared_track on public.shared_playlist_tracks;
create trigger echo_on_shared_track after insert or update or delete on public.shared_playlist_tracks
  for each row execute function public.echo_touch_playlist();

create or replace function public.echo_join_room(room_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  rid uuid;
begin
  select id into rid from rooms where rooms.code = trim(room_code) and active;
  if rid is null then return null; end if;
  insert into room_members (room_id, user_id) values (rid, auth.uid())
    on conflict (room_id, user_id) do update set last_seen = now();
  return rid;
end $$;

-- The room as everyone in it sees it, with the server's clock to stay in sync.
create or replace function public.echo_room(room uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r rooms;
begin
  if not echo_in_room(room) then return null; end if;
  update room_members set last_seen = now() where room_id = room and user_id = auth.uid();
  select * into r from rooms where rooms.id = room;
  return jsonb_build_object(
    'id', r.id, 'host', r.host, 'name', r.name, 'code', r.code, 'track', r.track, 'playing', r.playing,
    'position', r.position, 'queue', r.queue, 'active', r.active, 'updated_at', r.updated_at, 'now', now(),
    'members_control', r.members_control,
    -- Requests from listeners in the last 30 seconds; only the host carries them out.
    'commands', case when r.host = auth.uid() then (select coalesce(jsonb_agg(x order by x.id), '[]'::jsonb) from (
                  select c.id, c.action, c.value from room_commands c
                  where c.room_id = room and c.created_at > now() - interval '30 seconds' order by c.id) x)
                else '[]'::jsonb end,
    'members', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'username', p.username, 'display_name', p.display_name,
                  'avatar_color', p.avatar_color, 'avatar_url', p.avatar_url, 'host', p.id = r.host) order by p.id = r.host desc, m.last_seen), '[]'::jsonb)
                from (select r.host as user_id, now() as last_seen union
                      select user_id, last_seen from room_members where room_id = room and last_seen > now() - interval '45 seconds') m
                join profiles p on p.id = m.user_id),
    'messages', (select coalesce(jsonb_agg(x order by x.id), '[]'::jsonb) from (
                  select m.id, m.body, m.created_at as at, p.id as user_id, coalesce(nullif(p.display_name, ''), p.username) as name, p.avatar_color, p.avatar_url
                  from room_messages m join profiles p on p.id = m.user_id
                  where m.room_id = room order by m.id desc limit 60) x)
  );
end $$;

-- Anyone in the room can add a song to its queue.
create or replace function public.echo_room_queue(room uuid, song jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not echo_in_room(room) then return; end if;
  update rooms set queue = (rooms.queue || jsonb_build_array(song || jsonb_build_object('by', auth.uid())))
  where rooms.id = room and jsonb_array_length(rooms.queue) < 100;
end $$;

-- A listener asks the host's Echo to play, pause, skip or seek (when the host allows it).
create or replace function public.echo_room_command(room uuid, action text, value double precision default null) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from rooms r where r.id = room and r.active
                 and (r.host = auth.uid() or (r.members_control and echo_in_room(room)))) then
    return false;
  end if;
  insert into room_commands (room_id, user_id, action, value) values (room, auth.uid(), action, value);
  delete from room_commands where room_id = room and created_at < now() - interval '10 minutes';
  return true;
end $$;

-- Live rooms of friends, to join from the Online page.
drop function if exists public.echo_live_rooms();
create or replace function public.echo_live_rooms()
returns table (id uuid, name text, code text, host uuid, host_name text, avatar_color int, track jsonb, playing boolean, listeners bigint, avatar_url text)
language sql stable security definer set search_path = public as $$
  select r.id, r.name, r.code, r.host, coalesce(nullif(p.display_name, ''), p.username), p.avatar_color, r.track, r.playing,
         (select count(*) from room_members m where m.room_id = r.id and m.last_seen > now() - interval '45 seconds'), p.avatar_url
  from rooms r join profiles p on p.id = r.host
  where r.active and r.updated_at > now() - interval '6 hours'
    and (r.host = auth.uid() or echo_are_friends(r.host, auth.uid()) or echo_in_room(r.id))
  order by r.updated_at desc;
$$;

-- What friends sent you, newest first, with who sent it.
drop function if exists public.echo_inbox();
create or replace function public.echo_inbox()
returns table (id bigint, sender uuid, sender_name text, avatar_color int, kind text, title text, subtitle text,
               tracks jsonb, message text, seen boolean, created_at timestamptz, avatar_url text)
language sql stable security definer set search_path = public as $$
  select i.id, i.sender, coalesce(nullif(p.display_name, ''), p.username), p.avatar_color, i.kind, i.title, i.subtitle,
         i.tracks, i.message, i.seen, i.created_at, p.avatar_url
  from inbox i join profiles p on p.id = i.sender
  where i.recipient = auth.uid()
  order by i.id desc
  limit 200;
$$;

grant execute on function public.echo_username_available(text) to anon, authenticated;

-- MARK: Files (profile photos, playlist covers and the song a live room plays)
-- A public bucket: everyone reads with the link, and each account writes only in its own folder (<user id>/…).
insert into storage.buckets (id, name, public) values ('echo', 'echo', true)
  on conflict (id) do update set public = true;
drop policy if exists "echo files read" on storage.objects;
create policy "echo files read" on storage.objects for select to authenticated using (bucket_id = 'echo');
drop policy if exists "echo files add" on storage.objects;
create policy "echo files add" on storage.objects for insert to authenticated
  with check (bucket_id = 'echo' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "echo files change" on storage.objects;
create policy "echo files change" on storage.objects for update to authenticated
  using (bucket_id = 'echo' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'echo' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "echo files remove" on storage.objects;
create policy "echo files remove" on storage.objects for delete to authenticated
  using (bucket_id = 'echo' and (storage.foldername(name))[1] = auth.uid()::text);

-- Access for the app. Newer Supabase projects no longer grant this by default
-- ("permission denied for table/function"); Row Level Security above still decides which rows.
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on
  public.profiles, public.activity, public.friendships, public.listens,
  public.shared_playlists, public.shared_playlist_members, public.shared_playlist_tracks,
  public.rooms, public.room_members, public.room_messages, public.inbox,
  public.account_playlists
  to authenticated;
grant select on public.room_commands to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
