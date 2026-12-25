-- ============================================================
-- Gunners Medien: einmal im Supabase SQL Editor ausführen
-- (Dashboard → SQL Editor → New query → einfügen → Run)
-- Kann gefahrlos mehrmals ausgeführt werden.
-- ============================================================

-- 1. Neues Recht „Medien“: edit = Bearbeiten, tv = nur Bildschirm
alter table public.g_access add column if not exists medien text;
alter table public.g_access drop constraint if exists g_access_medien_check;
alter table public.g_access add constraint g_access_medien_check check (medien in ('edit','tv'));

-- 2. Rechte-Abfrage um Medien erweitern
create or replace function public.g_app(app text)
returns text language sql stable security definer set search_path = public as $$
  select case when a.status <> 'ok' then null
              when a.is_admin then 'admin'
              else case app when 'kabine' then a.kabine when 'shotmap' then a.shotmap when 'kasse' then a.kasse
                            when 'instagram' then a.instagram when 'medien' then a.medien end end
  from public.g_access a where a.user_id = auth.uid()
$$;
grant execute on function public.g_app(text) to authenticated;

-- Neue Personen melden sich ohne Rechte an (jetzt inkl. Medien)
drop policy if exists g_join on public.g_access;
create policy g_join on public.g_access for insert to authenticated
  with check (user_id = auth.uid() and status = 'wait' and not is_admin and kabine is null and shotmap is null
              and kasse is null and instagram is null and medien is null and teams = '{}'::jsonb);

-- 3. Inhalte des Medien-Bildschirms (Sponsoren, Folien, Spielplan, Taktung) in einer Zeile
create table if not exists public.md_state (
  id         text primary key,
  state      jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid()
);
alter table public.md_state enable row level security;
drop policy if exists md_read on public.md_state;
drop policy if exists md_insert on public.md_state;
drop policy if exists md_update on public.md_state;
create policy md_read on public.md_state for select to authenticated
  using (public.g_app('medien') is not null);
create policy md_insert on public.md_state for insert to authenticated
  with check (public.g_app('medien') in ('edit','admin'));
create policy md_update on public.md_state for update to authenticated
  using (public.g_app('medien') in ('edit','admin')) with check (public.g_app('medien') in ('edit','admin'));
-- Der Medien-Login (Nur Bildschirm) darf nur umschalten, welche Mannschaft läuft
drop policy if exists md_screen_insert on public.md_state;
drop policy if exists md_screen_update on public.md_state;
create policy md_screen_insert on public.md_state for insert to authenticated
  with check (id = 'screen' and public.g_app('medien') = 'tv');
create policy md_screen_update on public.md_state for update to authenticated
  using (id = 'screen' and public.g_app('medien') = 'tv') with check (id = 'screen' and public.g_app('medien') = 'tv');
do $$ begin alter publication supabase_realtime add table public.md_state; exception when duplicate_object then null; end $$;

-- 4. Speicher für hochgeladene Sponsor-Logos und Bilder (öffentlich lesbar, damit der Bildschirm sie zeigt)
insert into storage.buckets (id, name, public) values ('medien', 'medien', true) on conflict (id) do nothing;
drop policy if exists md_files_read on storage.objects;
drop policy if exists md_files_insert on storage.objects;
drop policy if exists md_files_update on storage.objects;
drop policy if exists md_files_delete on storage.objects;
create policy md_files_read on storage.objects for select to authenticated
  using (bucket_id = 'medien');
create policy md_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'medien' and public.g_app('medien') in ('edit','admin'));
create policy md_files_update on storage.objects for update to authenticated
  using (bucket_id = 'medien' and public.g_app('medien') in ('edit','admin'));
create policy md_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'medien' and public.g_app('medien') in ('edit','admin'));

-- 5. Medien liest: Spielstand aus der Shot Map und Gegner-Logos aus der Instagram-App
do $$ begin
  if to_regclass('public.sm_games') is not null then
    execute 'drop policy if exists md_sm_read on public.sm_games';
    execute $p$create policy md_sm_read on public.sm_games for select to authenticated
             using (public.g_app('medien') is not null)$p$;
    begin execute 'alter publication supabase_realtime add table public.sm_games'; exception when duplicate_object then null; end;
  end if;
  if to_regclass('public.ig_docs') is not null then
    execute 'drop policy if exists md_ig_logo_read on public.ig_docs';
    execute $p$create policy md_ig_logo_read on public.ig_docs for select to authenticated
             using (key like 'logo:%' and public.g_app('medien') is not null)$p$;
  end if;
  if to_regclass('public.ig_photos') is not null then
    execute 'drop policy if exists md_ig_photo_read on public.ig_photos';
    execute $p$create policy md_ig_photo_read on public.ig_photos for select to authenticated
             using (tab = 'logos' and public.g_app('medien') is not null)$p$;
  end if;
end $$;

-- 5b. Medien liest die Aufstellungen aller Mannschaften aus der Kabinen-App (Spieler und Spiele)
do $$ begin
  if to_regclass('public.kb_docs') is not null then
    execute 'drop policy if exists md_kb_read on public.kb_docs';
    execute $p$create policy md_kb_read on public.kb_docs for select to authenticated
             using (key ~ '^([a-z0-9-]+/)?(player|game):' and public.g_app('medien') is not null)$p$;
    begin execute 'alter publication supabase_realtime add table public.kb_docs'; exception when duplicate_object then null; end;
  end if;
end $$;

-- 6. Kontrolle
select coalesce(name, email) as person, status, is_admin as admin, medien from public.g_access order by created_at;
