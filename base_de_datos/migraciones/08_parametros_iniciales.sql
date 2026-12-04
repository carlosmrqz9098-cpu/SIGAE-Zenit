-- Migración 20261030220405 · parametros_iniciales
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 008 · Valores iniciales de configuración (RF-013)
-- 80 % y 5 MB definidos por el equipo; deben validarse con Servicios Extra-Escolares.
insert into sigae.parametro_sistema (clave, valor, descripcion) values
  ('asistencia_minima',         '80', 'Porcentaje mínimo de asistencia para acreditar (1 a 100)'),
  ('tamano_maximo_mb',          '5',  'Tamaño máximo por archivo de material en MB (1 a 20)'),
  ('fecha_cierre_evaluaciones', '',   'Fecha (AAAA-MM-DD) en que la tarea RF-009 cierra las evaluaciones');
