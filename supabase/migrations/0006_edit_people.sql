-- 火柴直接調整人手：移除夥伴、把夥伴換成鄰家女孩
-- 成案以後臨時有人不能來，不必只能「替換」成團隊夥伴。

-- 移除一位夥伴（已確認、邀請中、候補都可以）。
-- p_refill 為 true 時，照順位邀請下一位；false 時，空出來的位子由火柴自己處理。
create or replace function remove_person(p_assignment uuid, p_refill boolean default true) returns void
language plpgsql security definer as $$
declare
  a assignments;
  d case_days;
begin
  select * into a from assignments where id = p_assignment for update;
  if a.id is null or a.member_id is null then raise exception 'not_found'; end if;
  d := require_owner_of_day(a.case_day_id);
  if a.state not in ('confirmed', 'invited', 'queued') then raise exception 'cannot_remove'; end if;
  perform release_assignment(a.id, 'removed', 'removed');
  perform audit('remove_person', jsonb_build_object('assignment_id', a.id, 'member_id', a.member_id, 'refill', p_refill));
  if p_refill then perform dispatch(d.id); end if;
end $$;

-- 把已確認的夥伴換成鄰家女孩：位子直接交接，不觸發補位、不留取消紀錄
create or replace function replace_with_guest(p_assignment uuid, p_name text, p_wage int default null) returns uuid
language plpgsql security definer as $$
declare
  a assignments;
  d case_days;
  aid uuid;
begin
  select * into a from assignments where id = p_assignment for update;
  if a.id is null or a.member_id is null then raise exception 'not_found'; end if;
  d := require_owner_of_day(a.case_day_id);
  if a.state <> 'confirmed' then raise exception 'not_confirmed'; end if;
  if nullif(trim(coalesce(p_name, '')), '') is null then raise exception 'guest_name_required'; end if;

  update assignments set state = 'replaced', release_reason = 'replaced' where id = a.id;
  insert into assignments (case_day_id, guest_name, rank, state, direct, responded_at, created_at)
  values (d.id, trim(p_name), a.rank, 'confirmed', true, app_now(), app_now()) returning id into aid;
  if p_wage is not null then insert into assignment_wages (assignment_id, wage) values (aid, p_wage); end if;

  perform notify(a.member_id, 'replaced_out', day_summary(d.id) || jsonb_build_object('new_member_name', trim(p_name)));
  perform audit('replace_with_guest', jsonb_build_object('assignment_id', a.id, 'name', trim(p_name)));
  perform dispatch(d.id);
  return aid;
end $$;
