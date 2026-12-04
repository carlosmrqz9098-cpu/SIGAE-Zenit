-- Migración 20261114024733 · 10_pg_cron_tareas
-- Aplicada en Supabase (esquema sigae)

-- Tareas automáticas con pg_cron (decisión del equipo: publicar en Vercel).
create extension if not exists pg_cron;

-- RF-008: abrir y cerrar periodos, cada minuto.
select cron.schedule('sigae_abrir_cerrar_periodos', '* * * * *',
  $$select sigae.tarea_abrir_cerrar_periodos(now())$$);

-- RF-009: cerrar actividades, diario a las 00:05 de Pachuca (06:05 UTC; México no usa horario de verano).
select cron.schedule('sigae_cerrar_actividades', '5 6 * * *',
  $$select sigae.tarea_cerrar_actividades((now() at time zone 'America/Mexico_City')::date)$$);
