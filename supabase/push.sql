-- 우리집 열쇠: 새 거래 알림(웹 푸시) 신청 (12-08). Supabase 대시보드 → SQL Editor에 붙여 넣고 Run. 여러 번 실행해도 안전하다.
-- 저장하는 것: 기기 알림 주소(브라우저가 준 endpoint·키)와 알림 받을 단지 번호·면적·종류(우리 집 / 찜)·단지 이름(20자 — 알림 문구와 단지 번호 확인용)뿐. 사람 이름·연봉·현금·이메일은 없다.
-- 20261214-h01 B(대표 승인 12-14·미배포 — 배포 때 실장이 적용): 출근 조건 finds [{"w":"광화문","w2":"","min":45}] 최대 3개를 더 받는다. 역 이름(20자)·분(30·45·60)만 — 연봉·현금·검색 원문은 받지 않는다.
--   적용 순서: 이 파일을 먼저 Run → 그다음 index.html 배포(새 화면은 finds가 있을 때만 finds 키를 보낸다. 옛 함수(sub, apts)는 아래에서 지운다 — 새 함수가 finds 기본값 []로 같은 요청을 받는다).
-- 읽기·표시는 열쇠(ujk_admin.stats_key — stats.sql과 같은 값)를 아는 발송 작업만. 브라우저(anon)는 자기 endpoint로 넣고 지우기만 한다.

create table if not exists public.ujk_push (
  endpoint   text primary key,
  p256dh     text not null,
  auth       text not null,
  apts       jsonb not null default '[]'::jsonb,   -- [{"a":"11560-12","ar":59,"k":"home"|"cand","n":"단지 이름"}] 최대 30개. 단지 번호는 12-21 빌드부터 대장으로 고정(옛 번호는 push_send가 n으로 다시 찾음)
  last_sent  jsonb not null default '{}'::jsonb,   -- {"11560-12|59": 261203} 단지·면적별 마지막으로 알린 거래일(YYMMDD)
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ujk_push_size check (octet_length(apts::text) <= 8000 and octet_length(endpoint) <= 800)
);
-- 20261214-h01 B: 출근 조건(역·분)과 그 조건별 마지막으로 알린 거래일(last_sent에 "f|광화문||45": 261208 꼴로 같이 적는다)
alter table public.ujk_push add column if not exists finds jsonb not null default '[]'::jsonb;   -- [{"w":"광화문","w2":"","min":45}] 최대 3개
alter table public.ujk_push drop constraint if exists ujk_push_finds_size;
alter table public.ujk_push add constraint ujk_push_finds_size check (jsonb_typeof(finds) = 'array' and jsonb_array_length(finds) <= 3 and octet_length(finds::text) <= 600);
alter table public.ujk_push enable row level security;
alter table public.ujk_push force row level security;
revoke all on public.ujk_push from anon, authenticated, public;   -- 표는 아무도 직접 못 읽는다(아래 함수만)

-- 신청·갱신: 브라우저가 자기 endpoint로 부른다. 단지 목록·출근 조건은 통째로 바꾼다(둘 다 비우면 삭제).
--   finds는 w·w2·min 세 값만 골라 다시 만든다(다른 키는 버린다) — 브라우저가 무엇을 보내든 역 이름·분 말고는 저장되지 않는다.
drop function if exists public.ujk_push_save(json, json);   -- 같은 이름 두 벌이면 PostgREST가 {sub, apts} 요청을 어느 쪽으로 보낼지 못 고른다
create or replace function public.ujk_push_save(sub json, apts json, finds json default '[]'::json) returns void
language plpgsql security definer set search_path = '' as $$
declare ep text := sub->>'endpoint'; pk text := coalesce(sub->'keys'->>'p256dh', ''); au text := coalesce(sub->'keys'->>'auth', ''); f json; fs jsonb := '[]'::jsonb; w text; w2 text; m int;
begin
  if ep is null or ep !~ '^https://' or length(ep) > 800 then raise exception 'bad endpoint'; end if;
  if json_typeof(apts) <> 'array' or json_array_length(apts) > 30 then raise exception 'bad apts'; end if;
  if finds is null then finds := '[]'::json; end if;
  if json_typeof(finds) <> 'array' or json_array_length(finds) > 3 then raise exception 'bad finds'; end if;
  for f in select * from json_array_elements(finds) loop
    if json_typeof(f) <> 'object' then raise exception 'bad finds'; end if;
    w := btrim(coalesce(f->>'w', '')); w2 := btrim(coalesce(f->>'w2', ''));
    m := case when (f->>'min') ~ '^\d{1,3}$' then (f->>'min')::int else 0 end;
    if w = '' or length(w) > 20 or length(w2) > 20 or m not in (30, 45, 60) then raise exception 'bad finds'; end if;
    fs := fs || jsonb_build_array(jsonb_build_object('w', w, 'w2', w2, 'min', m));
  end loop;
  if json_array_length(apts) = 0 and jsonb_array_length(fs) = 0 then delete from public.ujk_push where endpoint = ep; return; end if;
  -- 12-20 보안 점검: 로그인 없이 부르는 함수라 저장 전에 세 가지를 막는다(지우기는 위에서 이미 끝나 영향 없음)
  --   ① 브라우저 회사의 알림 서버 주소만(구글·모질라·애플·MS) ② 키 길이·글자 ③ 새 기기는 전체 5,000대까지(무료 용량 보호 — 가까워지면 올린다. 이미 신청한 기기의 갱신은 막지 않음)
  if ep !~ '^https://(fcm\.googleapis\.com|jmt17\.google\.com|([a-z0-9-]+\.)+push\.services\.mozilla\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)+notify\.windows\.com)/' then raise exception 'bad endpoint host'; end if;
  if pk !~ '^[A-Za-z0-9_-]{80,100}={0,2}$' or au !~ '^[A-Za-z0-9_-]{16,40}={0,2}$' then raise exception 'bad keys'; end if;
  if not exists (select 1 from public.ujk_push where endpoint = ep) and (select count(*) from public.ujk_push) >= 5000 then raise exception 'push full'; end if;
  insert into public.ujk_push (endpoint, p256dh, auth, apts, finds)
    values (ep, pk, au, apts::jsonb, fs)
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth, apts = excluded.apts, finds = excluded.finds, updated_at = now();
end $$;
revoke all on function public.ujk_push_save(json, json, json) from public;
grant execute on function public.ujk_push_save(json, json, json) to anon, authenticated;

-- 발송 작업용: 열쇠를 아는 호출만 전체 목록을 읽고, 보낸 표시를 남기고, 사라진 주소를 지운다
create or replace function public.ujk_push_list(key text) returns json
language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  select (v = key) into ok from public.ujk_admin where k = 'stats_key';
  if not coalesce(ok, false) then raise exception 'forbidden'; end if;
  return coalesce((select json_agg(json_build_object('endpoint', endpoint, 'p256dh', p256dh, 'auth', auth, 'apts', apts, 'finds', finds, 'last_sent', last_sent)) from public.ujk_push), '[]'::json);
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
