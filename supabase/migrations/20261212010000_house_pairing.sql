create extension if not exists pgcrypto with schema extensions;

create table if not exists public.masrofna_homes (
  id uuid primary key default gen_random_uuid(),
  data jsonb not null,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (jsonb_typeof(data) = 'object')
);

create table if not exists public.masrofna_devices (
  token_hash text primary key,
  home_id uuid not null references public.masrofna_homes(id) on delete cascade,
  person_slot smallint not null check (person_slot in (1, 2)),
  role text not null check (role in ('owner', 'partner')),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  revoked_at timestamptz
);
create unique index if not exists masrofna_one_active_device_per_slot
  on public.masrofna_devices(home_id, person_slot) where revoked_at is null;

create table if not exists public.masrofna_pairing_codes (
  id uuid primary key default gen_random_uuid(),
  home_id uuid not null references public.masrofna_homes(id) on delete cascade,
  code_hash text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz,
  revoked_at timestamptz
);
create unique index if not exists masrofna_active_pair_code_hash
  on public.masrofna_pairing_codes(code_hash)
  where used_at is null and revoked_at is null;
create index if not exists masrofna_pair_codes_home on public.masrofna_pairing_codes(home_id, expires_at desc);

create table if not exists public.masrofna_pairing_rate_limit (
  singleton boolean primary key default true check (singleton),
  window_started_at timestamptz not null default now(),
  attempts integer not null default 0
);
insert into public.masrofna_pairing_rate_limit(singleton, attempts)
values (true, 0) on conflict (singleton) do nothing;

alter table public.masrofna_homes enable row level security;
alter table public.masrofna_devices enable row level security;
alter table public.masrofna_pairing_codes enable row level security;
alter table public.masrofna_pairing_rate_limit enable row level security;
revoke all on public.masrofna_homes, public.masrofna_devices, public.masrofna_pairing_codes, public.masrofna_pairing_rate_limit from public, anon, authenticated;

create or replace function public.masrofna_create_house(p_token text, p_data jsonb)
returns table (home_id uuid, revision bigint)
language plpgsql security definer set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_home_id uuid;
  v_role text;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'invalid_device_token' using errcode = '22023'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' or octet_length(p_data::text) > 20000000 then raise exception 'invalid_house_data' using errcode = '22023'; end if;
  v_hash := encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
  select d.home_id, d.role into v_home_id, v_role from public.masrofna_devices d where d.token_hash = v_hash and d.revoked_at is null;
  if found then
    if v_role <> 'owner' then raise exception 'device_already_joined' using errcode = '23505'; end if;
    return query select h.id, h.revision from public.masrofna_homes h where h.id = v_home_id;
    return;
  end if;
  insert into public.masrofna_homes(data) values (p_data) returning id into v_home_id;
  insert into public.masrofna_devices(token_hash, home_id, person_slot, role) values (v_hash, v_home_id, 1, 'owner');
  return query select v_home_id, 1::bigint;
end;
$$;

create or replace function public.masrofna_create_pairing_code(p_token text)
returns table (pairing_code text, expires_at timestamptz)
language plpgsql security definer set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_home_id uuid;
  v_random bytea;
  v_number bigint;
  v_code text;
  v_expiry timestamptz := now() + interval '15 minutes';
  v_inserted integer;
  v_try integer;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'invalid_device_token' using errcode = '22023'; end if;
  v_hash := encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
  select d.home_id into v_home_id from public.masrofna_devices d where d.token_hash = v_hash and d.role = 'owner' and d.revoked_at is null;
  if not found then raise exception 'owner_device_required' using errcode = '42501'; end if;
  update public.masrofna_pairing_codes set revoked_at = now() where home_id = v_home_id and used_at is null and revoked_at is null;
  update public.masrofna_devices set revoked_at = now() where home_id = v_home_id and person_slot = 2 and revoked_at is null;
  for v_try in 1..10 loop
    v_random := extensions.gen_random_bytes(7);
    v_number := (get_byte(v_random,0)::bigint * 281474976710656
      + get_byte(v_random,1)::bigint * 1099511627776
      + get_byte(v_random,2)::bigint * 4294967296
      + get_byte(v_random,3)::bigint * 16777216
      + get_byte(v_random,4)::bigint * 65536
      + get_byte(v_random,5)::bigint * 256
      + get_byte(v_random,6)::bigint) % 10000000000;
    v_code := lpad(v_number::text, 10, '0');
    insert into public.masrofna_pairing_codes(home_id, code_hash, expires_at)
      values (v_home_id, encode(extensions.digest(convert_to(v_code, 'UTF8'), 'sha256'), 'hex'), v_expiry)
      on conflict (code_hash) where used_at is null and revoked_at is null do nothing;
    get diagnostics v_inserted = row_count;
    if v_inserted = 1 then return query select v_code, v_expiry; return; end if;
  end loop;
  raise exception 'pairing_code_generation_failed';
end;
$$;

create or replace function public.masrofna_join_house(p_code text, p_token text)
returns table (home_id uuid, person_slot smallint, revision bigint, data jsonb)
language plpgsql security definer set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_code_hash text;
  v_home_id uuid;
  v_pair_id uuid;
  v_attempts integer;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' or p_code is null or p_code !~ '^[0-9]{10}$' then raise exception 'pairing_code_invalid_or_expired' using errcode = '22023'; end if;
  insert into public.masrofna_pairing_rate_limit(singleton, window_started_at, attempts)
    values (true, now(), 1)
    on conflict (singleton) do update set
      attempts = case when now() - public.masrofna_pairing_rate_limit.window_started_at >= interval '1 minute' then 1 else public.masrofna_pairing_rate_limit.attempts + 1 end,
      window_started_at = case when now() - public.masrofna_pairing_rate_limit.window_started_at >= interval '1 minute' then now() else public.masrofna_pairing_rate_limit.window_started_at end
    returning attempts into v_attempts;
  if v_attempts > 30 then raise exception 'pairing_rate_limited' using errcode = 'P0001'; end if;
  v_hash := encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
  if exists (select 1 from public.masrofna_devices d where d.token_hash = v_hash and d.revoked_at is null) then raise exception 'device_already_linked' using errcode = '23505'; end if;
  v_code_hash := encode(extensions.digest(convert_to(p_code, 'UTF8'), 'sha256'), 'hex');
  select c.id, c.home_id into v_pair_id, v_home_id from public.masrofna_pairing_codes c
    where c.code_hash = v_code_hash and c.used_at is null and c.revoked_at is null and c.expires_at > now() for update;
  if not found then raise exception 'pairing_code_invalid_or_expired' using errcode = '22023'; end if;
  if exists (select 1 from public.masrofna_devices d where d.home_id = v_home_id and d.person_slot = 2 and d.revoked_at is null) then raise exception 'partner_slot_occupied' using errcode = '23505'; end if;
  update public.masrofna_pairing_codes set used_at = now() where id = v_pair_id and used_at is null and revoked_at is null;
  insert into public.masrofna_devices(token_hash, home_id, person_slot, role) values (v_hash, v_home_id, 2, 'partner');
  return query select h.id, 2::smallint, h.revision, h.data from public.masrofna_homes h where h.id = v_home_id;
end;
$$;

create or replace function public.masrofna_load_house(p_token text)
returns table (home_id uuid, person_slot smallint, revision bigint, data jsonb)
language plpgsql security definer set search_path = pg_catalog, public, extensions
as $$
declare v_hash text;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'invalid_device_token' using errcode = '22023'; end if;
  v_hash := encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
  update public.masrofna_devices set last_seen_at = now() where token_hash = v_hash and revoked_at is null;
  if not found then raise exception 'device_not_linked' using errcode = '42501'; end if;
  return query select h.id, d.person_slot, h.revision, h.data from public.masrofna_devices d join public.masrofna_homes h on h.id = d.home_id where d.token_hash = v_hash and d.revoked_at is null;
end;
$$;

create or replace function public.masrofna_save_house(p_token text, p_revision bigint, p_data jsonb)
returns table (saved boolean, revision bigint, data jsonb)
language plpgsql security definer set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_home_id uuid;
  v_revision bigint;
  v_data jsonb;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'invalid_device_token' using errcode = '22023'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' or octet_length(p_data::text) > 20000000 then raise exception 'invalid_house_data' using errcode = '22023'; end if;
  v_hash := encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
  select d.home_id into v_home_id from public.masrofna_devices d where d.token_hash = v_hash and d.revoked_at is null;
  if not found then raise exception 'device_not_linked' using errcode = '42501'; end if;
  select h.revision, h.data into v_revision, v_data from public.masrofna_homes h where h.id = v_home_id for update;
  if v_revision <> p_revision then return query select false, v_revision, v_data; return; end if;
  update public.masrofna_homes set data = p_data, revision = masrofna_homes.revision + 1, updated_at = now() where id = v_home_id returning masrofna_homes.revision, masrofna_homes.data into v_revision, v_data;
  update public.masrofna_devices set last_seen_at = now() where token_hash = v_hash;
  return query select true, v_revision, v_data;
end;
$$;

revoke all on function public.masrofna_create_house(text, jsonb) from public;
revoke all on function public.masrofna_create_pairing_code(text) from public;
revoke all on function public.masrofna_join_house(text, text) from public;
revoke all on function public.masrofna_load_house(text) from public;
revoke all on function public.masrofna_save_house(text, bigint, jsonb) from public;
grant execute on function public.masrofna_create_house(text, jsonb) to anon, authenticated;
grant execute on function public.masrofna_create_pairing_code(text) to anon, authenticated;
grant execute on function public.masrofna_join_house(text, text) to anon, authenticated;
grant execute on function public.masrofna_load_house(text) to anon, authenticated;
grant execute on function public.masrofna_save_house(text, bigint, jsonb) to anon, authenticated;
