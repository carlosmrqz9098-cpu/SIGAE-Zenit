-- Migración 20261126024152 · 15_permisos_sexo_dirigida
-- Aplicada en Supabase (esquema sigae)

-- Igual que las demás columnas: RLS decide quién; aquí solo se habilita la columna nueva.
grant insert (dirigida_a), update (dirigida_a) on sigae.actividad to authenticated;
grant insert (sexo), update (sexo) on sigae.usuario to authenticated;
