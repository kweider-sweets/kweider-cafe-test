\set ON_ERROR_STOP on
-- Isolated synthetic regression harness. Run using psql only on a clean
-- local database named kweider_rewards_v5_fixture, never on Supabase.
DO $$ BEGIN
  IF current_database() <> 'kweider_rewards_v5_fixture'
     OR (inet_server_addr() IS NOT NULL AND inet_server_addr() NOT IN ('127.0.0.1'::inet,'::1'::inet))
     OR to_regclass('public.kweider_members') IS NOT NULL THEN
    RAISE EXCEPTION 'REFUSING_NONEMPTY_OR_NONLOCAL_TEST_DATABASE';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
create table public.kweider_members (
  id uuid primary key, points_balance integer not null check(points_balance>=0),
  reward_cycle integer not null default 1
);
create table public.kweider_reward_definitions (
  code text primary key, threshold_points int not null,
  active boolean not null default true, validity_days int not null default 60,
  message_en text not null, message_ar text not null
);
create table public.kweider_member_rewards (
  id uuid primary key default gen_random_uuid(), member_id uuid not null references public.kweider_members(id) on delete cascade,
  reward_code text not null references public.kweider_reward_definitions(code),
  cycle_number int not null, status text not null, issued_at timestamptz not null,
  expires_at timestamptz not null, unique(member_id,reward_code,cycle_number)
);
create table public.kweider_member_messages (
  id uuid primary key default gen_random_uuid(), member_id uuid not null references public.kweider_members(id) on delete cascade,
  message_type text, title_en text, title_ar text, body_en text, body_ar text,
  related_reward_id uuid references public.kweider_member_rewards(id), dedupe_key text unique,
  push_status text, expires_at timestamptz
);
insert into public.kweider_reward_definitions (code,threshold_points,message_en,message_ar) values
 ('discount_3',50,'50 reward','50'),('discount_5',100,'100 reward','100'),('breakfast_for_two',200,'200 reward','200');

CREATE OR REPLACE FUNCTION public.kweider_issue_rewards_and_messages(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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
CREATE OR REPLACE FUNCTION public.kweider_issue_rewards_after_points_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.points_balance > old.points_balance then
    perform public.kweider_issue_rewards_and_messages(new.id);
  end if;

  return new;
end;
$function$
;

create trigger kweider_members_issue_rewards after update of points_balance on public.kweider_members
for each row when (new.points_balance>old.points_balance)
execute function public.kweider_issue_rewards_after_points_change();

\ir 01-voucher-ledger.DRAFT.sql
insert into public.kweider_members(id,points_balance) values
('00000000-0000-0000-0000-000000000001',0), ('00000000-0000-0000-0000-000000000002',0),
('00000000-0000-0000-0000-000000000003',0), ('00000000-0000-0000-0000-000000000004',0);
update public.kweider_members set points_balance=100 where id='00000000-0000-0000-0000-000000000001';
update public.kweider_members set points_balance=99 where id='00000000-0000-0000-0000-000000000002';
update public.kweider_members set points_balance=300 where id='00000000-0000-0000-0000-000000000004';
-- A deliberately expired legacy reward must still block an online duplicate.
update public.kweider_member_rewards set status='expired'
where member_id='00000000-0000-0000-0000-000000000001' and reward_code='discount_5';
do $$begin
  if (select count(*) from public.kweider_member_rewards where reward_code='discount_5') <> 3
     or exists(select 1 from public.kweider_shopify_vouchers)
     or (select count(*) from public.kweider_member_rewards) <> 8 then
    raise exception 'DISABLED_FEATURE_CHANGED_EXISTING_ISSUANCE';
  end if;
end$$;

\ir 02-cutover.DRAFT.sql
update public.kweider_members set points_balance=200 where id='00000000-0000-0000-0000-000000000001';
update public.kweider_members set points_balance=300 where id='00000000-0000-0000-0000-000000000001';
update public.kweider_members set points_balance=100 where id='00000000-0000-0000-0000-000000000002';
update public.kweider_members set points_balance=100 where id='00000000-0000-0000-0000-000000000002';
update public.kweider_members set points_balance=99 where id='00000000-0000-0000-0000-000000000002';
update public.kweider_members set points_balance=100 where id='00000000-0000-0000-0000-000000000002';
update public.kweider_members set points_balance=500 where id='00000000-0000-0000-0000-000000000003';
update public.kweider_members set points_balance=301 where id='00000000-0000-0000-0000-000000000004';
do $$ begin
  if (select count(*) from public.kweider_shopify_vouchers) <> 5 then
    raise exception 'INCORRECT_RESERVATION_COUNT'; end if;
  if (select array_agg(cycle_number order by cycle_number) from public.kweider_shopify_vouchers where member_id='00000000-0000-0000-0000-000000000001') is distinct from array[2]
    or (select array_agg(cycle_number order by cycle_number) from public.kweider_shopify_vouchers where member_id='00000000-0000-0000-0000-000000000002') is distinct from array[1]
    or (select array_agg(cycle_number order by cycle_number) from public.kweider_shopify_vouchers where member_id='00000000-0000-0000-0000-000000000003') is distinct from array[1,2,3]
    or exists(select 1 from public.kweider_shopify_vouchers where member_id='00000000-0000-0000-0000-000000000004') then
    raise exception 'INVALID_RESERVATION_CYCLES'; end if;
  if (select count(*) from public.kweider_member_rewards where reward_code='discount_5') <> 3
    or not exists(select 1 from public.kweider_member_rewards where member_id='00000000-0000-0000-0000-000000000001' and reward_code='discount_5' and status='expired')
    or (select count(*) from public.kweider_member_rewards where reward_code='discount_3') <> 8
    or (select count(*) from public.kweider_member_rewards where reward_code='breakfast_for_two') <> 4 then
     raise exception 'LEGACY_OR_50_200_REWARDS_CHANGED'; end if;
  if (select sum(points_balance) from public.kweider_members) <> 1201 then
     raise exception 'POINTS_CHANGED_BY_VOUCHERS'; end if;
  if has_table_privilege('anon','public.kweider_shopify_vouchers','SELECT')
    or has_table_privilege('authenticated','public.kweider_shopify_vouchers','SELECT')
    or has_table_privilege('anon','public.kweider_shopify_voucher_control','SELECT')
    or has_function_privilege('anon','public.kweider_issue_rewards_and_messages(uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.kweider_issue_rewards_and_messages(uuid)','EXECUTE')
    or has_column_privilege('service_role','public.kweider_shopify_vouchers','cycle_number','UPDATE')
    or not has_column_privilege('service_role','public.kweider_shopify_vouchers','status','UPDATE') then
    raise exception 'UNEXPECTED_AUTHORIZATION'; end if;
end $$;
select 'PASS: isolated voucher ledger/cutover fixture' as result;
