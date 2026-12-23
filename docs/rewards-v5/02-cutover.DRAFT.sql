-- DRAFT ONLY. SEPARATE, ONE-WAY ACTIVATION. Do not run until Shopify,
-- staff/QR/reward regression, security, and backup/rollback have been verified.
-- Operator must take a fresh backup immediately before activation.
begin;
-- Serialize against ongoing checkout points updates so no crossing can fall
-- between the preflight snapshot and the switch.
lock table public.kweider_members in share row exclusive mode;
do $$
begin
  if not exists (
    select 1 from public.kweider_shopify_voucher_control
    where singleton and cutover_at is null
  ) then
    raise exception 'CUTOVER_ALREADY_ACTIVE_OR_CONTROL_MISSING';
  end if;
  if not exists (
    select 1 from public.kweider_reward_definitions
    where code='discount_5' and threshold_points=100 and active
  ) then
    raise exception 'LEGACY_DEFINITION_CHANGED';
  end if;
  if exists (
    select 1 from public.kweider_members m
    cross join lateral generate_series(1::bigint,(m.points_balance::bigint+100)/200) c(cycle)
    where not exists (
      select 1 from public.kweider_member_rewards r
      where r.member_id=m.id and r.reward_code='discount_5'
        and r.cycle_number=c.cycle
    )
  ) then
    raise exception 'LEGACY_ENTITLEMENTS_MISSING_REVIEW_REQUIRED';
  end if;
  if exists (select 1 from public.kweider_shopify_vouchers) then
    raise exception 'UNEXPECTED_PRE_CUTOVER_VOUCHERS';
  end if;
  update public.kweider_shopify_voucher_control
  set cutover_at=clock_timestamp()
  where singleton and cutover_at is null;
end;
$$;
commit;
-- Emergency pause must stop Shopify issuance/reconciliation workers, not clear
-- cutover_at or resume issuing new legacy rewards. Pending reservations remain.
