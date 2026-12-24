-- 只在 Supabase 上執行：額度資料表不直接開放，前端只能讀 get_line_quota
alter table line_quota enable row level security;
revoke all on line_quota from public, anon, authenticated;
revoke execute on function save_line_quota(int, int, boolean), get_line_quota() from public, anon, authenticated;
grant execute on function save_line_quota(int, int, boolean) to service_role;
grant execute on function get_line_quota() to authenticated;
