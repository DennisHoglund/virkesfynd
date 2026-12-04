-- Virkesfynd – databas och fotolagring i Supabase
-- Kör hela filen i Supabase: SQL Editor → New query → klistra in → Run.

-- 1. Tabell för fynd
create table if not exists public.fynd (
  id              uuid primary key default gen_random_uuid(),
  created_at      timestamptz not null default now(),
  created_by      uuid references auth.users(id) default auth.uid(),
  skapad_av_namn  text,
  lat             double precision not null,
  lng             double precision not null,
  noggrannhet     real,
  typ             text not null default 'vindfalle'
                  check (typ in ('vindfalle','timmer','ris','annat')),
  kommentar       text,
  fotos           text[] not null default '{}',
  status          text not null default 'kvar'
                  check (status in ('kvar','hamtad')),
  hamtad_at       timestamptz,
  hamtad_av_namn  text
);

alter table public.fynd enable row level security;

-- Bara inloggade användare (registrering avstängd i Supabase) får läsa och skriva
drop policy if exists "fynd_select" on public.fynd;
drop policy if exists "fynd_insert" on public.fynd;
drop policy if exists "fynd_update" on public.fynd;
drop policy if exists "fynd_delete" on public.fynd;
create policy "fynd_select" on public.fynd for select to authenticated using (true);
create policy "fynd_insert" on public.fynd for insert to authenticated with check (true);
create policy "fynd_update" on public.fynd for update to authenticated using (true) with check (true);
create policy "fynd_delete" on public.fynd for delete to authenticated using (true);

-- Uttryckliga rättigheter för Data API (krävs för tabeller som skapas efter 30 okt 2026,
-- t.ex. om filen körs i ett nytt projekt). Inloggade får CRUD; anon får inget.
revoke all on public.fynd from anon;
grant select, insert, update, delete on public.fynd to authenticated;
grant select, insert, update, delete on public.fynd to service_role;

-- Live-uppdateringar mellan enheter
do $$ begin
  alter publication supabase_realtime add table public.fynd;
exception when duplicate_object then null; end $$;

-- 2. Privat bucket för foton
insert into storage.buckets (id, name, public)
values ('foton', 'foton', false)
on conflict (id) do nothing;

drop policy if exists "foton_select" on storage.objects;
drop policy if exists "foton_insert" on storage.objects;
drop policy if exists "foton_update" on storage.objects;
drop policy if exists "foton_delete" on storage.objects;
create policy "foton_select" on storage.objects for select to authenticated using (bucket_id = 'foton');
create policy "foton_insert" on storage.objects for insert to authenticated with check (bucket_id = 'foton');
create policy "foton_update" on storage.objects for update to authenticated using (bucket_id = 'foton') with check (bucket_id = 'foton');
create policy "foton_delete" on storage.objects for delete to authenticated using (bucket_id = 'foton');

-- 3. Prioritet, trädslag och storlek (okt 2026)
alter table public.fynd add column if not exists prioritet text not null default 'normal';
alter table public.fynd add column if not exists tradslag text;
alter table public.fynd add column if not exists antal_stammar smallint;
alter table public.fynd add column if not exists diameter_cm smallint;
do $$ begin
  alter table public.fynd add constraint fynd_prioritet_check check (prioritet in ('normal','brattom','stig'));
exception when duplicate_object then null; end $$;

-- 4. Uppmätta stammar för volym/logg (okt 2026): [{"l": längd m, "d": diameter cm}, ...]
alter table public.fynd add column if not exists stammar jsonb;

-- 5. Ny typ: riskträd (okt 2026)
alter table public.fynd drop constraint if exists fynd_typ_check;
alter table public.fynd add constraint fynd_typ_check check (typ in ('vindfalle','timmer','ris','annat','risktrad'));

-- 6. Keepalive: anropas av GitHub Actions (.github/workflows/keepalive.yml)
-- varje dag så att gratisprojektet inte pausas. Returnerar bara 'ok' – ingen data.
-- Dec 2026: läser nu en rad ur fynd-tabellen. Ett rent "select 'ok'" rör ingen
-- användartabell och räknades inte som aktivitet av Supabase.
create or replace function public.keepalive() returns text
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from public.fynd limit 1;
  return 'ok';
end $$;
revoke all on function public.keepalive() from public;
grant execute on function public.keepalive() to anon, authenticated;
