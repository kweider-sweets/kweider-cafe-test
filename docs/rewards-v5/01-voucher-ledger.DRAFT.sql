-- DRAFT ONLY. Do not execute on production or place in migrations until an
-- isolated PostgreSQL/Supabase regression run and owner approval are complete.
-- No existing reward rows, points balances, or transactions are rewritten.
-- A separate activation script is deliberately gated until Shopify is ready.
begin;
create table public.kweider_shopify_voucher_control (
  singleton boolean primary key default true check (singleton),
  cutover_at timestamptz
);
insert into public.kweider_shopify_voucher_control (singleton,cutover_at) values (true,null);
alter table public.kweider_shopify_voucher_control enable row level security;
revoke all on table public.kweider_shopify_voucher_control from public,anon,authenticated,service_role;
grant select on table public.kweider_shopify_voucher_control to service_role;

create table public.kweider_shopify_vouchers (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.kweider_members(id) on delete cascade,
  cycle_number integer not null check (cycle_number between 1 and 10737418),
  threshold_points integer generated always as ((cycle_number-1)*200+100) stored,
  reserved_at timestamptz not null default now(),
  code text generated always as ('KWD-' || upper(replace(id::text,'-',''))) stored,
  status text not null default 'reserved'
    check (status in ('reserved','issuing','retry','active','used','expired','cancelled')),
  shopify_discount_id text,
  issued_at timestamptz,
  expires_at timestamptz,
  used_at timestamptz,
  shopify_order_id text,
  issue_attempts integer not null default 0 check (issue_attempts>=0),
  last_attempt_at timestamptz,
  lease_until timestamptz,
  unique(member_id,cycle_number),
  unique(code),
  unique(shopify_discount_id),
  check ((issued_at is null and expires_at is null) or
         (issued_at is not null and expires_at is not null and expires_at = issued_at + interval '1080 hours')),
  check (status not in ('active','used','expired') or
         (shopify_discount_id is not null and issued_at is not null and expires_at is not null)),
  check (status <> 'used' or (used_at is not null and shopify_order_id is not null))
);
alter table public.kweider_shopify_vouchers enable row level security;
revoke all on table public.kweider_shopify_vouchers from public,anon,authenticated,service_role;
grant select on table public.kweider_shopify_vouchers to service_role;
grant update (status,shopify_discount_id,issued_at,expires_at,used_at,shopify_order_id,
              issue_attempts,last_attempt_at,lease_until)
  on table public.kweider_shopify_vouchers to service_role;
-- No anonymous/authenticated policies or grants: server-only access.
-- The code is a stable reservation identity; it is NOT a valid voucher until
-- Shopify confirms creation and the status becomes active.

CREATE OR REPLACE FUNCTION public.kweider_issue_rewards_and_messages(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_points integer;
  v_cycle integer;
  v_cycle_points integer;
  v_cycle_size constant integer := 200;
  v_issued integer := 0;
begin
  select coalesce(points_balance, 0)
  into v_points
  from public.kweider_members
  where id = p_member_id
  for update;

  if not found then
    raise exception 'MEMBER_NOT_FOUND';
  end if;

  /*
    أمثلة:
    0 نقاط   = الدورة 1، التقدم 0
    200 نقطة = الدورة 1، التقدم 200
    201 نقطة = الدورة 2، التقدم 1
    400 نقطة = الدورة 2، التقدم 200
    460 نقطة = الدورة 3، التقدم 60
  */
  if v_points <= 0 then
    v_cycle := 1;
    v_cycle_points := 0;
  else
    v_cycle := ((v_points - 1) / v_cycle_size) + 1;
    v_cycle_points := ((v_points - 1) % v_cycle_size) + 1;
  end if;

  update public.kweider_members
  set reward_cycle = v_cycle
  where id = p_member_id;

  with cycle_status as (
    select
      generated_cycle as cycle_number,
      case
        when generated_cycle < v_cycle then v_cycle_size
        else v_cycle_points
      end as eligible_points
    from generate_series(1, v_cycle) as generated_cycle
  ),
  inserted_rewards as (
    insert into public.kweider_member_rewards (
      member_id,
      reward_code,
      cycle_number,
      status,
      issued_at,
      expires_at
    )
    select
      p_member_id,
      definition.code,
      cycle_status.cycle_number,
      'available',
      now(),
      now() + make_interval(days => definition.validity_days)
    from cycle_status
    cross join public.kweider_reward_definitions as definition
    where definition.active = true
      and definition.threshold_points <= cycle_status.eligible_points
      and (
        definition.code <> 'discount_5'
        or (
          not exists (
            select 1 from public.kweider_shopify_voucher_control c
            where c.singleton and c.cutover_at is not null
          )
          and not exists (
            select 1 from public.kweider_shopify_vouchers v
            where v.member_id = p_member_id and v.cycle_number = cycle_status.cycle_number
          )
        )
      )
    on conflict (member_id, reward_code, cycle_number)
      do nothing
    returning
      id,
      reward_code,
      cycle_number
  ),
  inserted_messages as (
    insert into public.kweider_member_messages (
      member_id,
      message_type,
      title_en,
      title_ar,
      body_en,
      body_ar,
      related_reward_id,
      dedupe_key,
      push_status,
      expires_at
    )
    select
      p_member_id,
      'reward_unlocked',
      'Reward unlocked!',
      'مكافأة جديدة!',
      definition.message_en
        || ' Valid for '
        || definition.validity_days
        || ' days.',
      definition.message_ar
        || ' صالحة لمدة '
        || definition.validity_days
        || ' يوماً.',
      inserted.id,
      'reward:'
        || p_member_id::text
        || ':'
        || inserted.reward_code
        || ':'
        || inserted.cycle_number::text,
      'pending',
      now() + make_interval(days => definition.validity_days)
    from inserted_rewards as inserted
    join public.kweider_reward_definitions as definition
      on definition.code = inserted.reward_code
    returning id
  )
  select count(*)
  into v_issued
  from inserted_rewards;

  return jsonb_build_object(
    'memberId', p_member_id,
    'points', v_points,
    'cycle', v_cycle,
    'cyclePoints', v_cycle_points,
    'cycleSize', v_cycle_size,
    'rewardsIssued', v_issued
  );
end;
$function$
;
-- Preserve the current service-role-only function access; no public RPC.
revoke execute on function public.kweider_issue_rewards_and_messages(uuid) from public,anon,authenticated;
grant execute on function public.kweider_issue_rewards_and_messages(uuid) to service_role;

create or replace function public.kweider_issue_rewards_after_points_change()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
begin
  if new.points_balance > old.points_balance then
    -- Existing issuance remains unchanged until cutover; afterwards it
    -- continues 50/200 and stops only NEW legacy 100-point rows.
    perform public.kweider_issue_rewards_and_messages(new.id);
    if exists (
      select 1 from public.kweider_shopify_voucher_control
      where singleton and cutover_at is not null
    ) then
      -- This AFTER UPDATE is in the same locked transaction as the actual
      -- balance change. No caller-provided balance, date, or member identity.
      insert into public.kweider_shopify_vouchers(member_id,cycle_number)
      select new.id, c.cycle::integer
      from generate_series(
        (old.points_balance::bigint+100)/200+1,
        (new.points_balance::bigint+100)/200
      ) as c(cycle)
      where not exists (
        select 1 from public.kweider_member_rewards r
        where r.member_id=new.id and r.reward_code='discount_5'
          and r.cycle_number=c.cycle
      )
      on conflict (member_id,cycle_number) do nothing;
    end if;
  end if;
  return new;
end;
$function$;
revoke execute on function public.kweider_issue_rewards_after_points_change() from public,anon,authenticated;
grant execute on function public.kweider_issue_rewards_after_points_change() to service_role;
commit;
-- Cutover remains NULL. Do NOT manually modify it or disable reward definitions.
