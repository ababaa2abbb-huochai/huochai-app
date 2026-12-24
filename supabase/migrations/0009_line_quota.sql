-- LINE 每月推播額度：用到八成提醒管理者；用完時在 App 裡提醒所有人
create table if not exists line_quota (
  id         int primary key default 1 check (id = 1),
  used       int not null default 0,
  quota      int,                       -- null：方案沒有上限
  exhausted  boolean not null default false,
  low_month  text,                      -- 哪個月已經提醒過「快用完」
  out_month  text,                      -- 哪個月已經提醒過「用完了」
  checked_at timestamptz
);

-- 伺服器查到用量後存起來。p_failed：LINE 已經因為額度用完拒絕發送
create or replace function save_line_quota(p_used int, p_quota int, p_failed boolean default false) returns void
language plpgsql security definer as $$
declare
  q line_quota;
  mon text := to_char(tw_today(), 'YYYY-MM');
  is_out boolean := p_failed or (p_quota is not null and p_used >= p_quota);
  body jsonb := jsonb_build_object('used', p_used, 'quota', p_quota);
  r record;
begin
  insert into line_quota (id) values (1) on conflict (id) do nothing;
  select * into q from line_quota where id = 1 for update;
  if is_out and q.out_month is distinct from mon then
    for r in select id from members where role = 'admin' and status = 'active' loop
      perform notify(r.id, 'quota_out', body);
    end loop;
    q.out_month := mon;
    q.low_month := mon;
  elsif p_quota is not null and p_used * 10 >= p_quota * 8 and q.low_month is distinct from mon then
    for r in select id from members where role = 'admin' and status = 'active' loop
      perform notify(r.id, 'quota_low', body);
    end loop;
    q.low_month := mon;
  end if;
  update line_quota set used = p_used, quota = p_quota, exhausted = is_out,
         low_month = q.low_month, out_month = q.out_month, checked_at = app_now()
   where id = 1;
end $$;

-- 前端：所有夥伴看得到「有沒有用完」；用量只有管理者看得到
create or replace function get_line_quota() returns jsonb
language plpgsql security definer stable as $$
declare
  me members := require_member();
  q line_quota;
begin
  select * into q from line_quota where id = 1;
  if q.id is null then return jsonb_build_object('exhausted', false); end if;
  if me.role <> 'admin' then return jsonb_build_object('exhausted', q.exhausted); end if;
  return jsonb_build_object('exhausted', q.exhausted, 'used', q.used, 'quota', q.quota, 'checked_at', q.checked_at);
end $$;
