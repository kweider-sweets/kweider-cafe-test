with cases(name,old_points,new_points,cutover,legacy,reserved,expected) as (values
('disabled',99,100,false,'{}'::int[],'{}'::int[],'{}'::int[]),
('zero',0,0,true,'{}','{}','{}'),
('49',0,49,true,'{}','{}','{}'),
('50',49,50,true,'{}','{}','{}'),
('99',50,99,true,'{}','{}','{}'),
('100',99,100,true,'{}','{}','{1}'),
('101',100,101,true,'{}','{}','{}'),
('199',100,199,true,'{}','{}','{}'),
('200',199,200,true,'{}','{}','{}'),
('201',200,201,true,'{}','{}','{}'),
('299',201,299,true,'{}','{}','{}'),
('300',299,300,true,'{}','{}','{2}'),
('400',300,400,true,'{}','{}','{}'),
('401',400,401,true,'{}','{}','{}'),
('500',499,500,true,'{}','{}','{3}'),
('three_cycle_jump',99,500,true,'{}','{}','{1,2,3}'),
('refund',100,99,true,'{}','{}','{}'),
('same_balance',100,100,true,'{}','{}','{}'),
('legacy_any_status',99,500,true,'{1,3}','{}','{2}'),
('reserved_retry',99,300,true,'{}','{1,2}','{}'),
('already_over_at_activation',450,450,true,'{}','{}','{}'),
('new_after_activation',450,501,true,'{}','{}','{3}'),
('upper_int_bound',2147483499,2147483647,true,'{}','{}','{10737418}')
), evaluated as (
  select t.name,t.expected,coalesce((select array_agg(c.cycle::int order by c.cycle)
    from generate_series((t.old_points::bigint+100)/200+1,(t.new_points::bigint+100)/200) as c(cycle)
    where t.cutover and t.new_points>t.old_points
      and not (c.cycle::int=any(t.legacy)) and not(c.cycle::int=any(t.reserved))), '{}'::int[]) as actual
  from cases t
)
select count(*) as cases, count(*) filter (where actual=expected) as passed,
coalesce(jsonb_agg(jsonb_build_object('name',name,'expected',expected,'actual',actual)) filter (where actual<>expected),'[]') as failed
from evaluated;