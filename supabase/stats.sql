-- 우리집 열쇠: 가입자 수 집계(주간 KPI용, 12-07). 개인정보 없이 '숫자'만 돌려준다.
-- Supabase 대시보드 → SQL Editor에 붙여 넣고 Run. 여러 번 실행해도 안전하다.
-- 열쇠 값(<STATS_KEY>)은 저장소에 쓰지 않는다 — 실제 값은 Claude 세션이 따로 건네고, 같은 값을 GitHub Secret UJK_STATS_KEY(jsbars-calc-data)에 둔다.

create table if not exists public.ujk_admin (k text primary key, v text not null);
alter table public.ujk_admin enable row level security;
alter table public.ujk_admin force row level security;
revoke all on public.ujk_admin from anon, authenticated, public;   -- 정책 없음 = 아무도 못 읽음(아래 함수만 읽는다)

insert into public.ujk_admin (k, v) values ('stats_key', '<STATS_KEY>')
  on conflict (k) do update set v = excluded.v;

create or replace function public.ujk_stats(key text) returns json
language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  select (v = key) into ok from public.ujk_admin where k = 'stats_key';
  if not coalesce(ok, false) then raise exception 'forbidden'; end if;
  return json_build_object(
    'users_total',   (select count(*) from auth.users),
    'users_new_7d',  (select count(*) from auth.users where created_at >= now() - interval '7 days'),
    'users_new_30d', (select count(*) from auth.users where created_at >= now() - interval '30 days'),
    'active_7d',     (select count(*) from auth.users where last_sign_in_at >= now() - interval '7 days'),
    'synced_total',  (select count(*) from public.ujk_sync),
    'synced_7d',     (select count(*) from public.ujk_sync where updated_at >= now() - interval '7 days'),
    'by_provider',   (select coalesce(json_object_agg(p, n), '{}'::json) from (
                        select coalesce(raw_app_meta_data->>'provider', 'x') p, count(*) n from auth.users group by 1) t)
  );
end $$;
revoke all on function public.ujk_stats(text) from public, authenticated;
grant execute on function public.ujk_stats(text) to anon;   -- 열쇠 값을 아는 호출만 통과
