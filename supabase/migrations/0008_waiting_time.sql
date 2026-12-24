-- 等待時間調整（2026-12-24）
--   距出班日 14 天以上：6 小時；8–13 天：2 小時；7 天內：自動算急件，候補全部同時邀請
--   夜間不倒數改成 23:00–06:00（原本 22:00–08:00）
--   對方當天出班中或野放，仍然等到 18:00 才開始倒數
create or replace function add_active_hours(p_start timestamptz, p_hours numeric) returns timestamptz
language plpgsql immutable as $$
declare
  cur timestamp := tw(p_start);
  remaining interval := make_interval(secs => p_hours * 3600);
  window_end timestamp;
begin
  loop
    if cur::time >= time '23:00' then
      cur := (cur::date + 1) + time '06:00';
    elsif cur::time < time '06:00' then
      cur := cur::date + time '06:00';
    end if;
    window_end := cur::date + time '23:00';
    if cur + remaining <= window_end then
      return tw_ts(cur + remaining);
    end if;
    remaining := remaining - (window_end - cur);
    cur := window_end;
  end loop;
end $$;

create or replace function reply_hours(p_invited_at timestamptz, p_day date) returns int
language sql immutable as $$
  select case
    when p_day - tw(p_invited_at)::date >= 14 then 6
    else 2
  end
$$;

create or replace function dispatch(p_case_day uuid) returns void
language plpgsql as $$
declare
  d case_days;
  c cases;
  remaining int;
  outstanding int;
  to_invite int;
  r record;
  dl timestamptz;
  now_ts timestamptz := app_now();
begin
  select * into d from case_days where id = p_case_day for update;
  if d.id is null or d.status <> 'active' or d.started then return; end if;
  select * into c from cases where id = d.case_id;
  if c.status <> 'active' then return; end if;

  remaining := d.need - confirmed_count(d.id);

  if remaining <= 0 then
    -- 額滿：還沒回覆的邀請全部關閉
    for r in select a.id, a.member_id from assignments a where a.case_day_id = d.id and a.state = 'invited' loop
      update assignments set state = 'full' where id = r.id;
      perform notify(r.member_id, 'closed_full', day_summary(d.id));
    end loop;
    if not d.full_notified then
      update case_days set full_notified = true where id = d.id;
      perform notify(c.owner_id, 'full', day_summary(d.id));
    end if;
    return;
  end if;

  if d.full_notified then
    update case_days set full_notified = false where id = d.id;
  end if;

  select count(*) into outstanding from assignments
   where case_day_id = d.id and state = 'invited' and not overdue;

  if d.urgent or d.day - tw_today() <= 7 then
    to_invite := 1000000;   -- 急件（手動，或出班日在 7 天內自動算急件）：候補全部同時邀請
  else
    to_invite := remaining - outstanding;
  end if;

  for r in
    select a.id, a.member_id, mb.status as member_status
      from assignments a join members mb on mb.id = a.member_id
     where a.case_day_id = d.id and a.state = 'queued'
     order by a.rank
  loop
    exit when to_invite <= 0;
    if r.member_status <> 'active' or member_busy(r.member_id, d.day, d.id) is not null then
      update assignments set state = 'skipped' where id = r.id;
      continue;
    end if;
    dl := compute_deadline(r.member_id, now_ts, d.day);
    update assignments
       set state = 'invited', invited_at = now_ts, deadline = dl, overdue = false
     where id = r.id;
    perform notify(r.member_id, 'invite',
      day_summary(d.id) || jsonb_build_object(
        'assignment_id', r.id,
        'deadline', dl,
        'wage', (select wage from assignment_wages where assignment_id = r.id)));
    to_invite := to_invite - 1;
  end loop;

  -- 候補用完：就算還在等回覆的人全部答應，人數也不夠，提醒火柴加人
  select count(*) into outstanding from assignments
   where case_day_id = d.id and state = 'invited' and not overdue;
  if not exists (select 1 from assignments where case_day_id = d.id and state = 'queued')
     and outstanding < remaining then
    if not d.exhausted_notified then
      update case_days set exhausted_notified = true where id = d.id;
      perform notify(c.owner_id, 'list_exhausted',
        day_summary(d.id) || jsonb_build_object('missing', remaining - outstanding));
    end if;
  else
    if d.exhausted_notified then
      update case_days set exhausted_notified = false where id = d.id;
    end if;
  end if;
end $$;
