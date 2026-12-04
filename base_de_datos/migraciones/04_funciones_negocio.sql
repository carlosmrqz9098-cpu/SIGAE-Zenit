-- Migración 20261030220124 · funciones_negocio
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 004 · Funciones de negocio
create function sigae.inscribir(p_id_actividad integer)
returns table (
  id_inscripcion      integer,
  estado_actividad    sigae.estado_actividad,
  lugares_disponibles integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_alumno       integer := sigae.id_usuario_actual();
  v_act          record;
  v_id_insc      integer;
  v_estado_insc  sigae.estado_inscripcion;
  v_inscritos    integer;
begin
  if v_alumno is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if sigae.rol_actual() <> 'Alumno' then
    raise exception 'Solo los alumnos pueden inscribirse en actividades' using errcode = 'SGA03';
  end if;

  select a.id_actividad, a.estado, a.cupo_maximo,
         p.estado as estado_periodo, p.fecha_hora_inicio, p.fecha_hora_fin
    into v_act
    from sigae.actividad a
    join sigae.periodo p on p.id_periodo = a.id_periodo
   where a.id_actividad = p_id_actividad
     for update of a;

  if not found then
    raise exception 'La actividad no existe' using errcode = 'SGN04';
  end if;

  if v_act.estado_periodo <> 'Activo'
     or now() <  v_act.fecha_hora_inicio
     or now() >= v_act.fecha_hora_fin then
    raise exception 'Inscripciones cerradas' using errcode = 'SGC03';
  end if;

  if v_act.estado not in ('Activa', 'Llena') then
    raise exception 'La actividad no está disponible para inscripción' using errcode = 'SGC04';
  end if;

  select i.id_inscripcion, i.estado
    into v_id_insc, v_estado_insc
    from sigae.inscripcion i
   where i.id_actividad = p_id_actividad
     and i.id_alumno = v_alumno
     for update;

  if v_estado_insc = 'Activa' then
    raise exception 'Ya estás inscrito en esta actividad' using errcode = 'SGC02';
  elsif v_estado_insc = 'Evaluada' then
    raise exception 'Tu inscripción en esta actividad ya fue evaluada' using errcode = 'SGC05';
  end if;

  select count(*) into v_inscritos
    from sigae.inscripcion i
   where i.id_actividad = p_id_actividad
     and i.estado = 'Activa';

  if v_inscritos >= v_act.cupo_maximo then
    raise exception 'El cupo se ha agotado para esta actividad' using errcode = 'SGC01';
  end if;

  if v_estado_insc = 'Cancelada' then
    update sigae.inscripcion i
       set estado = 'Activa', fecha_cancelacion = null, fecha_registro = now()
     where i.id_inscripcion = v_id_insc;
  else
    insert into sigae.inscripcion (id_actividad, id_alumno)
    values (p_id_actividad, v_alumno)
    returning sigae.inscripcion.id_inscripcion into v_id_insc;
  end if;

  insert into sigae.avance_academico (id_inscripcion)
  values (v_id_insc)
  on conflict on constraint avance_academico_pkey do nothing;

  if v_inscritos + 1 >= v_act.cupo_maximo then
    update sigae.actividad a set estado = 'Llena' where a.id_actividad = p_id_actividad;
  end if;

  return query
    select v_id_insc,
           (select a.estado from sigae.actividad a where a.id_actividad = p_id_actividad),
           v_act.cupo_maximo - (v_inscritos + 1);
end;
$$;
comment on function sigae.inscribir(integer) is
  'RF-003 · Inscribe al alumno de la sesión. Errores: SGA01, SGA03, SGN04, SGC01 cupo agotado, SGC02 ya inscrito, SGC03 periodo cerrado, SGC04, SGC05.';

create function sigae.cancelar_inscripcion(p_id_inscripcion integer)
returns table (
  id_inscripcion      integer,
  estado_actividad    sigae.estado_actividad,
  lugares_disponibles integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_alumno       integer := sigae.id_usuario_actual();
  v_id_actividad integer;
  v_propietario  integer;
  v_act          record;
  v_estado_insc  sigae.estado_inscripcion;
  v_inscritos    integer;
begin
  if v_alumno is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if sigae.rol_actual() <> 'Alumno' then
    raise exception 'Solo el alumno puede cancelar su inscripción' using errcode = 'SGA03';
  end if;

  select i.id_actividad, i.id_alumno into v_id_actividad, v_propietario
    from sigae.inscripcion i where i.id_inscripcion = p_id_inscripcion;

  if v_propietario is distinct from v_alumno then
    raise exception 'No tienes permiso sobre esta inscripción' using errcode = 'SGA03';
  end if;

  select a.id_actividad, a.estado, a.cupo_maximo,
         p.estado as estado_periodo, p.fecha_hora_inicio, p.fecha_hora_fin
    into v_act
    from sigae.actividad a
    join sigae.periodo p on p.id_periodo = a.id_periodo
   where a.id_actividad = v_id_actividad
     for update of a;

  select i.estado into v_estado_insc
    from sigae.inscripcion i where i.id_inscripcion = p_id_inscripcion
     for update;

  if v_estado_insc <> 'Activa' then
    raise exception 'La inscripción no está activa' using errcode = 'SGC05';
  end if;

  if v_act.estado_periodo <> 'Activo'
     or now() <  v_act.fecha_hora_inicio
     or now() >= v_act.fecha_hora_fin then
    raise exception 'El periodo de inscripción ya cerró; no es posible darse de baja' using errcode = 'SGC03';
  end if;

  update sigae.inscripcion i
     set estado = 'Cancelada', fecha_cancelacion = now()
   where i.id_inscripcion = p_id_inscripcion;

  if v_act.estado = 'Llena' then
    update sigae.actividad a set estado = 'Activa' where a.id_actividad = v_id_actividad;
  end if;

  select count(*) into v_inscritos
    from sigae.inscripcion i
   where i.id_actividad = v_id_actividad and i.estado = 'Activa';

  return query
    select p_id_inscripcion,
           (select a.estado from sigae.actividad a where a.id_actividad = v_id_actividad),
           v_act.cupo_maximo - v_inscritos;
end;
$$;
comment on function sigae.cancelar_inscripcion(integer) is
  'RF-012 · Baja del alumno de la sesión durante el periodo activo. Errores: SGA01, SGA03, SGC03, SGC05.';

create function sigae.guardar_metricas(
  p_id_inscripcion         integer,
  p_porcentaje_asistencia  numeric,
  p_evidencia_cumplida     boolean)
returns table (
  id_inscripcion             integer,
  porcentaje_asistencia      numeric,
  evidencia_cumplida         boolean,
  estatus_credito            sigae.estatus_credito,
  asistencia_minima_aplicada numeric)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor        integer := sigae.id_usuario_actual();
  v_id_actividad integer;
  v_id_alumno    integer;
  v_estado_insc  sigae.estado_inscripcion;
  v_estado_act   sigae.estado_actividad;
begin
  perform set_config('sigae.cierre_evaluaciones', 'off', true);

  if v_actor is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;

  select i.id_actividad, i.id_alumno, i.estado, a.estado
    into v_id_actividad, v_id_alumno, v_estado_insc, v_estado_act
    from sigae.inscripcion i
    join sigae.actividad a on a.id_actividad = i.id_actividad
   where i.id_inscripcion = p_id_inscripcion
     for update of i;

  if not found then
    raise exception 'La inscripción no existe' using errcode = 'SGN04';
  end if;

  if not sigae.puede_gestionar_actividad(v_id_actividad) then
    raise exception 'Solo el responsable asignado, el Personal o el Administrador pueden capturar métricas (RN-008)'
      using errcode = 'SGA03';
  end if;

  if v_id_alumno = v_actor then
    raise exception 'No puedes capturar tus propias métricas' using errcode = 'SGA03';
  end if;

  if v_estado_insc = 'Evaluada' then
    raise exception 'La actividad ya fue cerrada; no se pueden capturar métricas (RF-009)' using errcode = 'SGC05';
  elsif v_estado_insc <> 'Activa' then
    raise exception 'Solo se capturan métricas de alumnos con inscripción activa' using errcode = 'SGC05';
  end if;

  if v_estado_act not in ('Activa', 'Llena') then
    raise exception 'La actividad no admite captura en su estado actual' using errcode = 'SGC05';
  end if;

  if p_porcentaje_asistencia is null or p_porcentaje_asistencia < 0 or p_porcentaje_asistencia > 100 then
    raise exception 'La asistencia debe estar entre 0 y 100' using errcode = 'SGV01';
  end if;
  if p_evidencia_cumplida is null then
    raise exception 'Indica si la evidencia está cumplida' using errcode = 'SGV01';
  end if;

  return query
  update sigae.avance_academico av
     set porcentaje_asistencia = round(p_porcentaje_asistencia, 2),
         evidencia_cumplida    = p_evidencia_cumplida,
         id_usuario_captura    = v_actor,
         fecha_captura         = clock_timestamp()
   where av.id_inscripcion = p_id_inscripcion
  returning av.id_inscripcion, av.porcentaje_asistencia, av.evidencia_cumplida,
            av.estatus_credito, av.asistencia_minima_aplicada;
end;
$$;
comment on function sigae.guardar_metricas(integer, numeric, boolean) is
  'RF-005/RF-006 · Captura métricas y evalúa la acreditación. Errores: SGA01, SGA03, SGN04, SGC05, SGV01.';

create function sigae.guardar_metricas_lote(p_capturas jsonb)
returns table (
  id_inscripcion   integer,
  guardado         boolean,
  estatus_credito  sigae.estatus_credito,
  codigo_error     text,
  mensaje          text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fila   jsonb;
  v_id     integer;
  v_res    record;
begin
  if jsonb_typeof(p_capturas) is distinct from 'array' then
    raise exception 'Se esperaba un arreglo JSON de capturas' using errcode = 'SGV01';
  end if;

  for v_fila in select * from jsonb_array_elements(p_capturas) loop
    v_id := null;
    begin
      v_id := (v_fila ->> 'id_inscripcion')::integer;
      select * into v_res
        from sigae.guardar_metricas(
               v_id,
               (v_fila ->> 'porcentaje_asistencia')::numeric,
               (v_fila ->> 'evidencia_cumplida')::boolean);
      id_inscripcion := v_id; guardado := true; estatus_credito := v_res.estatus_credito;
      codigo_error := null; mensaje := null;
    exception when others then
      id_inscripcion := v_id; guardado := false; estatus_credito := null;
      codigo_error := sqlstate; mensaje := sqlerrm;
    end;
    return next;
  end loop;
end;
$$;

create function sigae.registrar_material(
  p_id_actividad    integer,
  p_nombre_original text,
  p_ruta_archivo    text,
  p_tipo_mime       text,
  p_tamano_bytes    bigint)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor integer := sigae.id_usuario_actual();
  v_id    integer;
begin
  if v_actor is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not exists (select 1 from sigae.actividad a where a.id_actividad = p_id_actividad) then
    raise exception 'La actividad no existe' using errcode = 'SGN04';
  end if;
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'Solo el responsable asignado, el Personal o el Administrador pueden subir materiales (RN-008)'
      using errcode = 'SGA03';
  end if;
  if p_tamano_bytes is null or p_tamano_bytes > 2147483647 then
    raise exception 'Tamaño de archivo inválido' using errcode = 'SGV01';
  end if;

  begin
    insert into sigae.material (id_actividad, id_usuario_carga, nombre_original,
                                ruta_archivo, tipo_mime, tamano_bytes)
    values (p_id_actividad, v_actor, p_nombre_original, p_ruta_archivo,
            lower(p_tipo_mime), p_tamano_bytes::integer)
    returning sigae.material.id_material into v_id;
  exception when check_violation then
    raise exception 'Formato no permitido. Solo se aceptan PDF, DOCX, JPG y PNG' using errcode = 'SGV01';
  end;
  return v_id;
end;
$$;

create function sigae.eliminar_material(p_id_material integer)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id_actividad integer;
  v_ruta         text;
begin
  if sigae.id_usuario_actual() is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  select m.id_actividad, m.ruta_archivo into v_id_actividad, v_ruta
    from sigae.material m where m.id_material = p_id_material;
  if not found then
    raise exception 'El material no existe' using errcode = 'SGN04';
  end if;
  if not sigae.puede_gestionar_actividad(v_id_actividad) then
    raise exception 'No tienes permiso para eliminar este material' using errcode = 'SGA03';
  end if;
  delete from sigae.material m where m.id_material = p_id_material;
  return v_ruta;
end;
$$;

create function sigae.catalogo(p_busqueda text default null)
returns table (
  id_actividad        integer,
  nombre              text,
  descripcion         text,
  dias                text,
  hora_inicio         time,
  hora_fin            time,
  aula                text,
  ubicacion           text,
  responsable         text,
  cupo_maximo         integer,
  inscritos           integer,
  lugares_disponibles integer,
  estado              sigae.estado_actividad,
  periodo_abierto     boolean,
  ya_inscrito         boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_usuario integer := sigae.id_usuario_actual();
begin
  if v_usuario is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;

  return query
  select a.id_actividad, a.nombre::text, a.descripcion::text, a.dias::text,
         a.hora_inicio, a.hora_fin, au.nombre::text, au.ubicacion::text, u.nombre::text,
         a.cupo_maximo,
         coalesce(c.inscritos, 0)::integer,
         greatest(a.cupo_maximo - coalesce(c.inscritos, 0), 0)::integer,
         a.estado,
         (p.estado = 'Activo' and now() >= p.fecha_hora_inicio and now() < p.fecha_hora_fin),
         exists (select 1 from sigae.inscripcion i2
                  where i2.id_actividad = a.id_actividad
                    and i2.id_alumno = v_usuario and i2.estado = 'Activa')
    from sigae.actividad a
    join sigae.periodo p  on p.id_periodo = a.id_periodo
    join sigae.aula au    on au.id_aula = a.id_aula
    join sigae.usuario u  on u.id_usuario = a.id_responsable
    left join lateral (
      select count(*) as inscritos
        from sigae.inscripcion i
       where i.id_actividad = a.id_actividad and i.estado = 'Activa') c on true
   where a.estado in ('Activa', 'Llena')
     and (p_busqueda is null or a.nombre ilike '%' || p_busqueda || '%')
   order by a.nombre;
end;
$$;

create function sigae.mis_inscripciones()
returns table (
  id_inscripcion        integer,
  id_actividad          integer,
  actividad             text,
  dias                  text,
  hora_inicio           time,
  hora_fin              time,
  aula                  text,
  ubicacion             text,
  responsable           text,
  estado_inscripcion    sigae.estado_inscripcion,
  porcentaje_asistencia numeric,
  evidencia_cumplida    boolean,
  estatus_credito       sigae.estatus_credito,
  puede_darse_de_baja   boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_alumno integer := sigae.id_usuario_actual();
begin
  if v_alumno is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;

  return query
  select i.id_inscripcion, a.id_actividad, a.nombre::text, a.dias::text,
         a.hora_inicio, a.hora_fin, au.nombre::text, au.ubicacion::text, u.nombre::text,
         i.estado, av.porcentaje_asistencia, av.evidencia_cumplida, av.estatus_credito,
         (i.estado = 'Activa' and p.estado = 'Activo'
          and now() >= p.fecha_hora_inicio and now() < p.fecha_hora_fin)
    from sigae.inscripcion i
    join sigae.actividad a        on a.id_actividad = i.id_actividad
    join sigae.periodo p          on p.id_periodo = a.id_periodo
    join sigae.aula au            on au.id_aula = a.id_aula
    join sigae.usuario u          on u.id_usuario = a.id_responsable
    join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
   where i.id_alumno = v_alumno
     and i.estado in ('Activa', 'Evaluada')
   order by i.fecha_registro desc;
end;
$$;

create function sigae.mis_grupos()
returns table (
  id_actividad integer,
  nombre       text,
  dias         text,
  hora_inicio  time,
  hora_fin     time,
  aula         text,
  estado       sigae.estado_actividad,
  inscritos    integer,
  cupo_maximo  integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_usuario integer := sigae.id_usuario_actual();
begin
  if v_usuario is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  return query
  select a.id_actividad, a.nombre::text, a.dias::text, a.hora_inicio, a.hora_fin,
         au.nombre::text, a.estado,
         (select count(*)::integer from sigae.inscripcion i
           where i.id_actividad = a.id_actividad and i.estado = 'Activa'),
         a.cupo_maximo
    from sigae.actividad a
    join sigae.aula au on au.id_aula = a.id_aula
   where a.id_responsable = v_usuario
     and a.estado <> 'Inactiva'
   order by a.nombre;
end;
$$;

create function sigae.lista_grupo(p_id_actividad integer)
returns table (
  id_inscripcion        integer,
  id_alumno             integer,
  matricula             text,
  nombre                text,
  estado_inscripcion    sigae.estado_inscripcion,
  porcentaje_asistencia numeric,
  evidencia_cumplida    boolean,
  estatus_credito       sigae.estatus_credito,
  fecha_evaluacion      timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if sigae.id_usuario_actual() is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No tienes permiso para consultar la lista de este grupo' using errcode = 'SGA03';
  end if;
  return query
  select i.id_inscripcion, u.id_usuario, u.matricula::text, u.nombre::text, i.estado,
         av.porcentaje_asistencia, av.evidencia_cumplida, av.estatus_credito, av.fecha_evaluacion
    from sigae.inscripcion i
    join sigae.usuario u           on u.id_usuario = i.id_alumno
    join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
   where i.id_actividad = p_id_actividad
     and i.estado in ('Activa', 'Evaluada')
   order by u.nombre;
end;
$$;

create function sigae.cuenta_bloqueada(p_correo text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select count(*) >= 5
    from sigae.intento_acceso t
   where lower(t.correo) = lower(p_correo)
     and not t.exitoso
     and t.fecha > clock_timestamp() - interval '15 minutes'
     and t.fecha > coalesce((select max(s.fecha) from sigae.intento_acceso s
                              where lower(s.correo) = lower(p_correo) and s.exitoso),
                            '-infinity'::timestamptz)
$$;

create function sigae.registrar_intento_acceso(p_correo text, p_exitoso boolean)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into sigae.intento_acceso (correo, exitoso) values (lower(btrim(p_correo)), p_exitoso);
  return sigae.cuenta_bloqueada(p_correo);
end;
$$;

create function sigae.purgar_intentos_acceso(p_dias integer default 30)
returns integer
language sql
security definer
set search_path = ''
as $$
  with borrados as (
    delete from sigae.intento_acceso t
     where t.fecha < clock_timestamp() - make_interval(days => p_dias)
    returning 1)
  select count(*)::integer from borrados
$$;
