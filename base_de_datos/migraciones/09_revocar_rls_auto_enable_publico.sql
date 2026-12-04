-- Migración 20261030221011 · revocar_rls_auto_enable_publico
-- Aplicada en Supabase (esquema sigae)

-- La función la usa el event trigger ensure_rls (activa RLS en tablas nuevas de public).
-- Nadie debe poder llamarla por la API REST; el event trigger sigue funcionando sin este permiso.
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
