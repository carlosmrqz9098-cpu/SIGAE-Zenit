-- Migración 20261030215837 · esquema_inicial
-- Aplicada en Supabase (esquema sigae)

-- =============================================================================
-- SIGAE · Migración 001 · Esquema inicial
-- Fuente: SIGAE_Proyecto_Finalparte3, cap. 15 (tablas 34 a 45) y sección 9.
-- =============================================================================
create schema if not exists sigae;
comment on schema sigae is
  'SIGAE: Sistema de Gestión de Actividades Extraescolares (ITP). Esquema privado, no expuesto por la Data API.';

alter default privileges in schema sigae revoke execute on functions from public;
revoke all on schema sigae from public;

create type sigae.rol_usuario as enum ('Administrador', 'Personal', 'Docente', 'Alumno');
create type sigae.estado_periodo as enum ('Programado', 'Activo', 'Cerrado');
create type sigae.estado_actividad as enum ('Borrador', 'Activa', 'Llena', 'Cerrada', 'Inactiva');
create type sigae.estado_inscripcion as enum ('Activa', 'Cancelada', 'Evaluada');
create type sigae.estatus_credito as enum ('Pendiente', 'Acreditado', 'No acreditado');

create table sigae.usuario (
  id_usuario      integer generated always as identity primary key,
  id_auth         uuid         not null unique
                               references auth.users (id) on delete restrict,
  matricula       varchar(10)  unique,
  nombre          varchar(150) not null,
  correo          varchar(150) not null,
  rol             sigae.rol_usuario not null,
  activo          boolean      not null default true,
  creado_en       timestamptz  not null default now(),
  actualizado_en  timestamptz  not null default now(),
  constraint usuario_nombre_no_vacio check (btrim(nombre) <> ''),
  constraint usuario_correo_formato  check (correo ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  constraint usuario_matricula_segun_rol check ((rol = 'Alumno') = (matricula is not null)),
  constraint usuario_matricula_no_vacia  check (matricula is null or btrim(matricula) <> '')
);
comment on table sigae.usuario is 'Cuentas de las personas que usan SIGAE, con su rol y si están activas (RF-011).';
comment on column sigae.usuario.id_auth is 'Identificador de la cuenta en Supabase Auth (auth.users.id).';

create table sigae.periodo (
  id_periodo         integer generated always as identity primary key,
  nombre             varchar(100) not null unique,
  fecha_hora_inicio  timestamptz  not null,
  fecha_hora_fin     timestamptz  not null,
  estado             sigae.estado_periodo not null default 'Programado',
  fecha_activacion   timestamptz,
  fecha_cierre_real  timestamptz,
  creado_en          timestamptz  not null default now(),
  constraint periodo_nombre_no_vacio check (btrim(nombre) <> ''),
  constraint periodo_fin_posterior   check (fecha_hora_fin > fecha_hora_inicio)
);
comment on table sigae.periodo is 'Periodos de inscripción con fecha y hora de inicio y fin (RF-001).';

create table sigae.aula (
  id_aula    integer generated always as identity primary key,
  nombre     varchar(100) not null unique,
  ubicacion  varchar(150),
  capacidad  integer      not null,
  constraint aula_nombre_no_vacio check (btrim(nombre) <> ''),
  constraint aula_capacidad_positiva check (capacidad > 0)
);
comment on table sigae.aula is 'Espacios donde se imparten las actividades.';

create table sigae.actividad (
  id_actividad    integer generated always as identity primary key,
  id_periodo      integer      not null references sigae.periodo (id_periodo) on delete restrict,
  id_aula         integer      not null references sigae.aula (id_aula) on delete restrict,
  id_responsable  integer      not null references sigae.usuario (id_usuario) on delete restrict,
  nombre          varchar(100) not null,
  descripcion     varchar(500),
  dias            varchar(60)  not null,
  hora_inicio     time         not null,
  hora_fin        time         not null,
  cupo_maximo     integer      not null,
  estado          sigae.estado_actividad not null default 'Borrador',
  creado_en       timestamptz  not null default now(),
  constraint actividad_nombre_no_vacio check (btrim(nombre) <> ''),
  constraint actividad_dias_no_vacio   check (btrim(dias) <> ''),
  constraint actividad_hora_fin_posterior check (hora_fin > hora_inicio),
  constraint actividad_cupo_positivo   check (cupo_maximo > 0)
);
comment on table sigae.actividad is 'Actividades extraescolares con responsable, aula, horario, cupo y estado (RF-002).';
comment on column sigae.actividad.estado is
  'Borrador, Activa, Llena, Cerrada o Inactiva. Llena/Activa la mantiene el motor de inscripciones dentro de la misma transacción (RIES-004).';

create table sigae.inscripcion (
  id_inscripcion     integer generated always as identity primary key,
  id_actividad       integer     not null references sigae.actividad (id_actividad) on delete restrict,
  id_alumno          integer     not null references sigae.usuario (id_usuario) on delete restrict,
  fecha_registro     timestamptz not null default now(),
  estado             sigae.estado_inscripcion not null default 'Activa',
  fecha_cancelacion  timestamptz,
  constraint inscripcion_unica_por_alumno unique (id_actividad, id_alumno),
  constraint inscripcion_cancelacion_coherente check ((estado = 'Cancelada') = (fecha_cancelacion is not null))
);
comment on table sigae.inscripcion is 'Relación entre un alumno y una actividad (RF-003, RF-012).';

create table sigae.avance_academico (
  id_inscripcion             integer      primary key
                                          references sigae.inscripcion (id_inscripcion) on delete cascade,
  porcentaje_asistencia      numeric(5,2) not null default 0,
  evidencia_cumplida         boolean      not null default false,
  estatus_credito            sigae.estatus_credito not null default 'Pendiente',
  fecha_evaluacion           timestamptz,
  asistencia_minima_aplicada numeric(5,2),
  id_usuario_captura         integer      references sigae.usuario (id_usuario) on delete restrict,
  fecha_captura              timestamptz,
  constraint avance_asistencia_rango check (porcentaje_asistencia between 0 and 100),
  constraint avance_minimo_rango     check (asistencia_minima_aplicada is null
                                            or asistencia_minima_aplicada between 1 and 100)
);
comment on table sigae.avance_academico is
  'Asistencia, evidencia y estatus del crédito de cada inscripción. El estatus lo calcula el sistema (RF-006, RN-003).';

create table sigae.material (
  id_material       integer generated always as identity primary key,
  id_actividad      integer      not null references sigae.actividad (id_actividad) on delete cascade,
  id_usuario_carga  integer      not null references sigae.usuario (id_usuario) on delete restrict,
  nombre_original   varchar(255) not null,
  ruta_archivo      varchar(500) not null unique,
  tipo_mime         varchar(100) not null,
  tamano_bytes      integer      not null,
  fecha_carga       timestamptz  not null default now(),
  constraint material_tamano_positivo check (tamano_bytes > 0),
  constraint material_tipo_permitido check (tipo_mime in (
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg',
    'image/png')),
  constraint material_extension_coherente check (
       (tipo_mime = 'application/pdf' and lower(nombre_original) ~ '\.pdf$')
    or (tipo_mime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
                                     and lower(nombre_original) ~ '\.docx$')
    or (tipo_mime = 'image/jpeg'      and lower(nombre_original) ~ '\.(jpg|jpeg)$')
    or (tipo_mime = 'image/png'       and lower(nombre_original) ~ '\.png$'))
);
comment on table sigae.material is 'Metadatos de los archivos de apoyo de cada actividad (RF-007). El contenido está en el volumen del servidor.';

create table sigae.parametro_sistema (
  clave                  varchar(50)  primary key,
  valor                  varchar(100) not null,
  descripcion            varchar(255),
  actualizado_en         timestamptz  not null default now(),
  id_usuario_actualiza   integer      references sigae.usuario (id_usuario) on delete restrict,
  constraint parametro_clave_valida check (clave in
    ('asistencia_minima', 'tamano_maximo_mb', 'fecha_cierre_evaluaciones'))
);
comment on table sigae.parametro_sistema is 'Valores configurables por el administrador (RF-013).';
