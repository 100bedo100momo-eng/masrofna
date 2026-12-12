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
