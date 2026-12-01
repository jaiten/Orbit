-- Account deletion for the live schema. The beta hardening migration that first defined this
-- endpoint was never applied, and orbit_records/orbit_devices have no foreign key to auth.users,
-- so the synced planner and device list are removed explicitly before the account itself.
-- The caller identity comes only from the verified JWT, never from an argument.
create or replace function public.orbit_delete_account() returns boolean
language plpgsql security definer set search_path='' as $$
declare uid uuid := auth.uid();
begin
  if uid is null or not orbit_private.session_allowed() then
    raise exception 'Sign in required' using errcode='42501';
  end if;
  delete from public.orbit_records where user_id=uid;
  delete from public.orbit_devices where user_id=uid;
  delete from auth.users where id=uid;
  return found;
end $$;

revoke all on function public.orbit_delete_account() from public, anon;
grant execute on function public.orbit_delete_account() to authenticated;
