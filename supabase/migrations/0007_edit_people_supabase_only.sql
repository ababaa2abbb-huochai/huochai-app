-- 只在 Supabase 上執行：開放新函式給登入的夥伴呼叫
revoke execute on function remove_person(uuid, boolean), replace_with_guest(uuid, text, int) from public, anon, authenticated;
grant execute on function remove_person(uuid, boolean), replace_with_guest(uuid, text, int) to authenticated;
