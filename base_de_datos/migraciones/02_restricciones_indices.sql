-- Migración 20261030215859 · restricciones_indices
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 002 · Restricciones entre filas, índices y tablas de soporte
alter table sigae.periodo
  add constraint periodo_sin_traslape
  exclude using gist (tstzrange(fecha_hora_inicio, fecha_hora_fin, '[)') with &&);

create unique index periodo_un_solo_activo
  on sigae.periodo ((true)) where estado = 'Activo';

create unique index usuario_correo_unico on sigae.usuario (lower(correo));

create index actividad_periodo_estado_idx on sigae.actividad (id_periodo, estado);
create index actividad_responsable_idx    on sigae.actividad (id_responsable);
create index actividad_aula_idx           on sigae.actividad (id_aula);
create index inscripcion_actividad_activa_idx
  on sigae.inscripcion (id_actividad) where estado = 'Activa';
create index inscripcion_alumno_idx        on sigae.inscripcion (id_alumno, estado);
create index material_actividad_idx        on sigae.material (id_actividad);
create index material_usuario_idx          on sigae.material (id_usuario_carga);
create index avance_usuario_captura_idx    on sigae.avance_academico (id_usuario_captura);
create index periodo_estado_idx            on sigae.periodo (estado);

create table sigae.bitacora (
  id_bitacora        bigint generated always as identity primary key,
  fecha              timestamptz not null default clock_timestamp(),
  id_usuario         integer,
  id_auth            uuid,
  origen             varchar(10) not null,
  operacion          varchar(10) not null,
  entidad            varchar(50) not null,
  id_registro        varchar(50) not null,
  valores_anteriores jsonb,
  valores_nuevos     jsonb,
  constraint bitacora_origen_valido    check (origen in ('usuario', 'sistema')),
  constraint bitacora_operacion_valida check (operacion in ('INSERT', 'UPDATE', 'DELETE'))
);
comment on table sigae.bitacora is
  'Historial inmutable de altas, bajas, cambios de cupo, estados, métricas, parámetros y roles (RNF-012).';
create index bitacora_entidad_idx on sigae.bitacora (entidad, id_registro);
create index bitacora_fecha_idx   on sigae.bitacora (fecha);
create index bitacora_usuario_idx on sigae.bitacora (id_usuario);

create table sigae.ejecucion_tarea (
  id_ejecucion  bigint generated always as identity primary key,
  tarea         varchar(40) not null,
  inicio        timestamptz not null,
  fin           timestamptz not null default clock_timestamp(),
  resultado     varchar(12) not null,
  detalle       jsonb,
  error         text,
  constraint ejecucion_tarea_valida check (tarea in
    ('abrir_cerrar_periodos', 'cerrar_actividades', 'respaldo', 'prueba_restauracion')),
  constraint ejecucion_resultado_valido check (resultado in ('Exitosa', 'Sin cambios', 'Fallida')),
  constraint ejecucion_error_si_falla check ((resultado = 'Fallida') = (error is not null))
);
comment on table sigae.ejecucion_tarea is 'Registro de ejecuciones de tareas programadas y respaldos.';
create index ejecucion_tarea_idx on sigae.ejecucion_tarea (tarea, inicio desc);

create table sigae.intento_acceso (
  id_intento  bigint generated always as identity primary key,
  correo      varchar(150) not null,
  exitoso     boolean      not null,
  fecha       timestamptz  not null default clock_timestamp()
);
comment on table sigae.intento_acceso is
  'Intentos de inicio de sesión. FastAPI los registra para bloquear 15 min tras 5 fallos (RNF-007).';
create index intento_acceso_correo_idx on sigae.intento_acceso (lower(correo), fecha desc);
