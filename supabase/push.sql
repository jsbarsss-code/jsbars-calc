-- 우리집 열쇠: 새 거래 알림(웹 푸시) 신청 (12-08). Supabase 대시보드 → SQL Editor에 붙여 넣고 Run. 여러 번 실행해도 안전하다.
-- 저장하는 것: 기기 알림 주소(브라우저가 준 endpoint·키)와 알림 받을 단지 번호·면적·종류(우리 집 / 찜)뿐. 이름·연봉·현금·이메일은 없다.
-- 읽기·표시는 열쇠(ujk_admin.stats_key — stats.sql과 같은 값)를 아는 발송 작업만. 브라우저(anon)는 자기 endpoint로 넣고 지우기만 한다.

create table if not exists public.ujk_push (
  endpoint   text primary key,
  p256dh     text not null,
  auth       text not null,
  apts       jsonb not null default '[]'::jsonb,   -- [{"a":"11560-12","ar":59,"k":"home"|"cand","n":"단지 이름"}] 최대 30개
  last_sent  jsonb not null default '{}'::jsonb,   -- {"11560-12|59": 261203} 단지·면적별 마지막으로 알린 거래일(YYMMDD)
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ujk_push_size check (octet_length(apts::text) <= 8000 and octet_length(endpoint) <= 800)
);
alter table public.ujk_push enable row level security;
alter table public.ujk_push force row level security;
revoke all on public.ujk_push from anon, authenticated, public;   -- 표는 아무도 직접 못 읽는다(아래 함수만)

-- 신청·갱신: 브라우저가 자기 endpoint로 부른다. 단지 목록은 통째로 바꾼다(비우면 삭제).
create or replace function public.ujk_push_save(sub json, apts json) returns void
language plpgsql security definer set search_path = '' as $$
declare ep text := sub->>'endpoint';
begin
  if ep is null or ep !~ '^https://' or length(ep) > 800 then raise exception 'bad endpoint'; end if;
  if json_typeof(apts) <> 'array' or json_array_length(apts) > 30 then raise exception 'bad apts'; end if;
  if json_array_length(apts) = 0 then delete from public.ujk_push where endpoint = ep; return; end if;
  insert into public.ujk_push (endpoint, p256dh, auth, apts)
    values (ep, sub->'keys'->>'p256dh', sub->'keys'->>'auth', apts::jsonb)
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth, apts = excluded.apts, updated_at = now();
end $$;
revoke all on function public.ujk_push_save(json, json) from public;
grant execute on function public.ujk_push_save(json, json) to anon, authenticated;

-- 발송 작업용: 열쇠를 아는 호출만 전체 목록을 읽고, 보낸 표시를 남기고, 사라진 주소를 지운다
create or replace function public.ujk_push_list(key text) returns json
language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  select (v = key) into ok from public.ujk_admin where k = 'stats_key';
  if not coalesce(ok, false) then raise exception 'forbidden'; end if;
  return coalesce((select json_agg(json_build_object('endpoint', endpoint, 'p256dh', p256dh, 'auth', auth, 'apts', apts, 'last_sent', last_sent)) from public.ujk_push), '[]'::json);
end $$;
create or replace function public.ujk_push_mark(key text, ep text, sent json) returns void
language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  select (v = key) into ok from public.ujk_admin where k = 'stats_key';
  if not coalesce(ok, false) then raise exception 'forbidden'; end if;
  update public.ujk_push set last_sent = last_sent || sent::jsonb where endpoint = ep;
end $$;
create or replace function public.ujk_push_drop(key text, ep text) returns void
language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  select (v = key) into ok from public.ujk_admin where k = 'stats_key';
  if not coalesce(ok, false) then raise exception 'forbidden'; end if;
  delete from public.ujk_push where endpoint = ep;
end $$;
revoke all on function public.ujk_push_list(text) from public, authenticated;
revoke all on function public.ujk_push_mark(text, text, json) from public, authenticated;
revoke all on function public.ujk_push_drop(text, text) from public, authenticated;
grant execute on function public.ujk_push_list(text) to anon;
grant execute on function public.ujk_push_mark(text, text, json) to anon;
grant execute on function public.ujk_push_drop(text, text) to anon;
