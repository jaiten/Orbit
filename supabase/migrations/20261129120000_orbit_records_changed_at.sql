-- Incremental pull: every write stamps the record with the server time, so devices ask only for records
-- changed since the newest stamp they have seen (deleted records keep their row as a tombstone, so they
-- arrive the same way). Writes still go through orbit_put; revisions and conflict checks are unchanged.
--
-- Clients overlap each pull by a couple of minutes (a write that commits a moment after a later stamp is
-- still picked up) and keep a rare full key/revision comparison as a safety net. Until this migration is
-- applied, clients see the missing column and keep using that full comparison on every pass.
alter table public.orbit_records
  add column updated_at timestamptz not null default clock_timestamp();

create function orbit_private.orbit_records_stamp() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end $$;
revoke all on function orbit_private.orbit_records_stamp() from public, anon, authenticated;

create trigger orbit_records_stamp
  before insert or update on public.orbit_records
  for each row execute function orbit_private.orbit_records_stamp();

-- The pull reads one account's records in stamp order.
create index orbit_records_changes on public.orbit_records (user_id, updated_at, key);
