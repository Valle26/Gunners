-- ============================================================
-- Gunners Medien für alle Mannschaften: einmal im Supabase SQL Editor ausführen
-- (Dashboard → SQL Editor → New query → einfügen → Run)
-- Kann gefahrlos mehrmals ausgeführt werden.
-- ============================================================

-- 1. Der Medien-Login (Nur Bildschirm) darf umschalten, welche Mannschaft läuft, sonst weiterhin nichts ändern
drop policy if exists md_screen_insert on public.md_state;
drop policy if exists md_screen_update on public.md_state;
create policy md_screen_insert on public.md_state for insert to authenticated
  with check (id = 'screen' and public.g_app('medien') = 'tv');
create policy md_screen_update on public.md_state for update to authenticated
  using (id = 'screen' and public.g_app('medien') = 'tv') with check (id = 'screen' and public.g_app('medien') = 'tv');

-- 2. Medien liest Spieler und Spiele aller Mannschaften aus der Kabinen-App (für die Aufstellung)
do $$ begin
  if to_regclass('public.kb_docs') is not null then
    execute 'drop policy if exists md_kb_read on public.kb_docs';
    execute $p$create policy md_kb_read on public.kb_docs for select to authenticated
             using (key ~ '^([a-z0-9-]+/)?(player|game):' and public.g_app('medien') is not null)$p$;
    begin execute 'alter publication supabase_realtime add table public.kb_docs'; exception when duplicate_object then null; end;
  end if;
end $$;

-- 3. Kontrolle: hier müssen 3 Zeilen stehen
select tablename as tabelle, policyname as regel from pg_policies
where policyname in ('md_screen_insert', 'md_screen_update', 'md_kb_read') order by 1, 2;
