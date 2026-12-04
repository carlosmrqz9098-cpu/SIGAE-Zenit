-- Migración 20261114024731 · 09_storage_materiales
-- Aplicada en Supabase (esquema sigae)

-- Bucket privado para los materiales de las actividades (RN-008).
-- Solo el backend (llave secreta) lee y escribe; el navegador usa URLs firmadas temporales.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('materiales', 'materiales', false, 20971520,
        array['application/pdf',
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              'image/jpeg', 'image/png'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;
