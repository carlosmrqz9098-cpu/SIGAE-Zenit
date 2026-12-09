-- Migración 21 · 20_bajas_constancia_asistencia
-- Aplicada en Supabase (esquema sigae)
--
-- Decisiones de Carlos (08/12/2026):
--   1) La constancia solo se entrega cuando la actividad ya se cerró (inscripción Evaluada).
--   2) El alumno ya no se da de baja solo: únicamente el Administrador, con motivo obligatorio.
--   3) INC-10: una actividad con inscritos solo se desactiva mientras el periodo de inscripción
--      sigue abierto; sus inscripciones se cancelan y los alumnos quedan libres. Si ya cerró, no se permite.
--   4) La asistencia sale solo del pase de lista por día; la fecha se valida.

-- ============================================================ 2) Bajas solo por el Administrador
alter table sigae.inscripcion
  add column if not exists motivo_cancelacion text,
  add column if not exists id_usuario_cancela integer references sigae.usuario (id_usuario) on delete restrict;
comment on column sigae.inscripcion.motivo_cancelacion is 'Por qué se canceló la inscripción (baja por el Administrador o actividad cancelada).';
comment on column sigae.inscripcion.id_usuario_cancela is 'Quién canceló la inscripción.';
create index if not exists inscripcion_id_usuario_cancela_idx on sigae.inscripcion (id_usuario_cancela);

-- La función anterior queda solo como aviso para quien intente darse de baja por su cuenta.
create or replace function sigae.cancelar_inscripcion(p_id_inscripcion integer)
returns table (id_inscripcion integer, estado_actividad sigae.estado_actividad, lugares_disponibles integer)
language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'Una vez inscrito debes terminar la actividad. Las bajas solo las hace Servicios Extra-Escolares en casos especiales'
    using errcode = 'SGA03';
end;
$$;

create function sigae.dar_de_baja(p_id_inscripcion integer, p_motivo text)
returns table (id_inscripcion integer, correo text, alumno text, actividad text, lugares_disponibles integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor   integer := sigae.id_usuario_actual();
  v_motivo  text := btrim(coalesce(p_motivo, ''));
  v_id_act  integer;
  v_estado  sigae.estado_inscripcion;
  v_cupo    integer;
  v_n       integer;
begin
  if v_actor is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not sigae.es_admin() then
    raise exception 'Solo el Administrador puede dar de baja a un alumno' using errcode = 'SGA03';
  end if;
  if length(v_motivo) < 5 or length(v_motivo) > 300 then
    raise exception 'Escribe el motivo de la baja (de 5 a 300 caracteres)' using errcode = 'SGV01';
  end if;

  select i.id_actividad into v_id_act from sigae.inscripcion i where i.id_inscripcion = p_id_inscripcion;
  if not found then
    raise exception 'La inscripción no existe' using errcode = 'SGN04';
  end if;

  select a.cupo_maximo into v_cupo from sigae.actividad a where a.id_actividad = v_id_act for update;
  select i.estado into v_estado from sigae.inscripcion i where i.id_inscripcion = p_id_inscripcion for update;

  if v_estado = 'Evaluada' then
    raise exception 'La actividad ya se cerró y el crédito es definitivo; no se puede dar de baja' using errcode = 'SGC05';
  elsif v_estado <> 'Activa' then
    raise exception 'La inscripción ya estaba cancelada' using errcode = 'SGC05';
  end if;

  update sigae.inscripcion i
     set estado = 'Cancelada', fecha_cancelacion = now(),
         motivo_cancelacion = v_motivo, id_usuario_cancela = v_actor
   where i.id_inscripcion = p_id_inscripcion;

  update sigae.actividad a set estado = 'Activa' where a.id_actividad = v_id_act and a.estado = 'Llena';

  select count(*) into v_n from sigae.inscripcion i where i.id_actividad = v_id_act and i.estado = 'Activa';

  return query
    select i.id_inscripcion, u.correo::text, u.nombre::text, a.nombre::text, v_cupo - v_n
      from sigae.inscripcion i
      join sigae.usuario u on u.id_usuario = i.id_alumno
      join sigae.actividad a on a.id_actividad = i.id_actividad
     where i.id_inscripcion = p_id_inscripcion;
end;
$$;
comment on function sigae.dar_de_baja(integer, text) is
  'RF-012 · Baja de un alumno en un caso especial. Solo el Administrador y con motivo. Errores: SGA01, SGA03, SGN04, SGC05, SGV01.';

-- ============================================================ 1) Constancia solo después del cierre
create or replace function sigae.mi_constancia(p_id_inscripcion integer)
returns table(folio text, alumno text, matricula text, actividad text, periodo text,
              responsable text, porcentaje_asistencia numeric, fecha_evaluacion timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_alumno integer := sigae.id_usuario_actual();
begin
  if v_alumno is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  return query
  select 'SIGAE-' || lpad(i.id_inscripcion::text, 6, '0'), u.nombre::text, u.matricula::text,
         a.nombre::text, p.nombre::text, r.nombre::text, av.porcentaje_asistencia, av.fecha_evaluacion
    from sigae.inscripcion i
    join sigae.usuario u on u.id_usuario = i.id_alumno
    join sigae.actividad a on a.id_actividad = i.id_actividad
    join sigae.periodo p on p.id_periodo = a.id_periodo
    left join sigae.usuario r on r.id_usuario = a.id_responsable
    join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
   where i.id_inscripcion = p_id_inscripcion
     and i.id_alumno = v_alumno
     and i.estado = 'Evaluada'
     and av.estatus_credito = 'Acreditado';
  if not found then
    raise exception 'La constancia estará disponible cuando se cierre la actividad y tu crédito quede acreditado'
      using errcode = 'SGN05';
  end if;
end;
$$;

-- mis_inscripciones ya no ofrece "darse de baja" (cambia el tipo de resultado: se vuelve a crear).
drop function sigae.mis_inscripciones();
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
  constancia_disponible boolean)
language plpgsql stable security definer set search_path = '' as $$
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
         (i.estado = 'Evaluada' and av.estatus_credito = 'Acreditado')
    from sigae.inscripcion i
    join sigae.actividad a        on a.id_actividad = i.id_actividad
    join sigae.aula au            on au.id_aula = a.id_aula
    join sigae.usuario u          on u.id_usuario = a.id_responsable
    join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
   where i.id_alumno = v_alumno
     and i.estado in ('Activa', 'Evaluada')
   order by i.fecha_registro desc;
end;
$$;

-- ============================================================ 3) INC-10: desactivar actividades con inscritos
create function sigae.desactivar_actividad(p_id_actividad integer)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor     integer := sigae.id_usuario_actual();
  v_act       record;
  v_n         integer;
  v_avisar    jsonb;
begin
  if v_actor is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not sigae.es_personal_o_admin() then
    raise exception 'Solo el Administrador o el Personal pueden desactivar actividades' using errcode = 'SGA03';
  end if;

  select a.id_actividad, a.nombre, a.estado, p.estado as estado_periodo, p.fecha_hora_inicio, p.fecha_hora_fin
    into v_act
    from sigae.actividad a join sigae.periodo p on p.id_periodo = a.id_periodo
   where a.id_actividad = p_id_actividad
     for update of a;
  if not found then
    raise exception 'La actividad no existe' using errcode = 'SGN04';
  end if;
  if v_act.estado in ('Inactiva', 'Cerrada') then
    raise exception 'La actividad ya está %', lower(v_act.estado::text) using errcode = 'SGC05';
  end if;

  select count(*) into v_n from sigae.inscripcion i
   where i.id_actividad = p_id_actividad and i.estado = 'Activa';

  if v_n > 0 and (v_act.estado_periodo <> 'Activo'
                  or now() <  v_act.fecha_hora_inicio
                  or now() >= v_act.fecha_hora_fin) then
    raise exception 'Hay % % cursándola y el periodo de inscripción ya cerró: no podrían elegir otra actividad. Cambia el responsable o el aula en lugar de desactivarla',
      v_n, case when v_n = 1 then 'alumno' else 'alumnos' end
      using errcode = 'SGC12';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('correo', u.correo, 'nombre', u.nombre) order by u.nombre), '[]'::jsonb)
    into v_avisar
    from sigae.inscripcion i join sigae.usuario u on u.id_usuario = i.id_alumno
   where i.id_actividad = p_id_actividad and i.estado = 'Activa';

  update sigae.inscripcion i
     set estado = 'Cancelada', fecha_cancelacion = now(),
         motivo_cancelacion = 'La actividad fue cancelada por Servicios Extra-Escolares',
         id_usuario_cancela = v_actor
   where i.id_actividad = p_id_actividad and i.estado = 'Activa';

  update sigae.actividad a set estado = 'Inactiva' where a.id_actividad = p_id_actividad;

  return jsonb_build_object('id_actividad', p_id_actividad, 'estado', 'Inactiva',
                            'actividad', v_act.nombre, 'cancelados', v_avisar);
end;
$$;
comment on function sigae.desactivar_actividad(integer) is
  'INC-10 · Desactiva una actividad. Con inscritos solo mientras el periodo de inscripción está abierto; cancela sus inscripciones.';

-- Ninguna actividad puede quedar inactiva con alumnos cursándola (protege también el UPDATE directo).
create function sigae.tg_actividad_inactiva_sin_inscritos()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.estado = 'Inactiva' and old.estado is distinct from 'Inactiva'
     and sigae.inscritos_activos(old.id_actividad) > 0 then
    raise exception 'La actividad tiene alumnos inscritos; usa la opción Desactivar para cancelar sus inscripciones y avisarles'
      using errcode = 'SGC12';
  end if;
  return new;
end;
$$;
create trigger actividad_inactiva_sin_inscritos
  before update of estado on sigae.actividad
  for each row execute function sigae.tg_actividad_inactiva_sin_inscritos();

-- ============================================================ 4) Asistencia solo por pase de lista
-- ¿La fecha cae en un día de la actividad? Si el texto de días no se entiende, no se bloquea.
create function sigae.es_dia_de_clase(p_dias text, p_fecha date)
returns boolean language plpgsql immutable set search_path = '' as $$
declare
  v_txt    text := lower(translate(coalesce(p_dias, ''), 'ÁÉÍÓÚáéíóú', 'aeiouaeiou'));
  v_claves text[] := array['lun', 'mar', 'mie', 'jue', 'vie', 'sab', 'dom'];
  v_alguno boolean := false;
  i        integer;
begin
  for i in 1..7 loop
    if v_txt ~ ('(^|[^a-z])' || v_claves[i]) then
      v_alguno := true;
      if i = extract(isodow from p_fecha)::integer then
        return true;
      end if;
    end if;
  end loop;
  return not v_alguno;
end;
$$;

-- Porcentaje de asistencia según las listas (solo cuenta clases desde que se inscribió). Null si no hay listas.
create function sigae.porcentaje_por_lista(p_id_inscripcion integer)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when count(*) = 0 then null
              else round(100.0 * count(*) filter (where ac.presente) / count(*), 2) end
    from sigae.asistencia_clase ac
    join sigae.inscripcion i on i.id_inscripcion = ac.id_inscripcion
   where ac.id_inscripcion = p_id_inscripcion
     and ac.fecha >= (i.fecha_registro at time zone sigae.zona_horaria())::date
$$;

create or replace function sigae.lista_asistencia(p_id_actividad integer, p_fecha date)
returns table(id_inscripcion integer, matricula text, nombre text, presente boolean,
              clases integer, asistencias integer)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No eres responsable de esta actividad' using errcode = 'SGA03';
  end if;
  return query
  select i.id_inscripcion, u.matricula::text, u.nombre::text,
         (select ac.presente from sigae.asistencia_clase ac
           where ac.id_inscripcion = i.id_inscripcion and ac.fecha = p_fecha),
         (select count(*)::integer from sigae.asistencia_clase ac
           where ac.id_inscripcion = i.id_inscripcion
             and ac.fecha >= (i.fecha_registro at time zone sigae.zona_horaria())::date),
         (select count(*)::integer from sigae.asistencia_clase ac
           where ac.id_inscripcion = i.id_inscripcion and ac.presente
             and ac.fecha >= (i.fecha_registro at time zone sigae.zona_horaria())::date)
    from sigae.inscripcion i
    join sigae.usuario u on u.id_usuario = i.id_alumno
   where i.id_actividad = p_id_actividad and i.estado = 'Activa'
     and (i.fecha_registro at time zone sigae.zona_horaria())::date <= p_fecha
   order by u.nombre;
end;
$$;

create or replace function sigae.pasar_lista(p_id_actividad integer, p_fecha date, p_lista jsonb)
returns table(id_inscripcion integer, guardado boolean, porcentaje_asistencia numeric,
              estatus_credito sigae.estatus_credito, codigo_error text, mensaje text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_usuario integer := sigae.id_usuario_actual();
  v_act     record;
  v_hoy     date := (now() at time zone sigae.zona_horaria())::date;
  v_inicio  date;
  v_cierre  date := sigae.param_fecha_cierre_evaluaciones();
  v_fila    jsonb;
  v_id      integer;
  v_pct     numeric;
  v_evid    boolean;
  v_res     record;
begin
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No eres responsable de esta actividad' using errcode = 'SGA03';
  end if;
  select a.estado, a.dias, p.fecha_hora_inicio into v_act
    from sigae.actividad a join sigae.periodo p on p.id_periodo = a.id_periodo
   where a.id_actividad = p_id_actividad;
  if not found then
    raise exception 'La actividad no existe' using errcode = 'SGN04';
  end if;
  if v_act.estado not in ('Activa', 'Llena') then
    raise exception 'Solo se puede pasar lista en actividades activas' using errcode = 'SGC10';
  end if;

  v_inicio := (v_act.fecha_hora_inicio at time zone sigae.zona_horaria())::date;
  if p_fecha is null or p_fecha > v_hoy then
    raise exception 'No puedes pasar lista de un día que todavía no llega' using errcode = 'SGV04';
  end if;
  if p_fecha < v_inicio then
    raise exception 'Ese día es antes de que empezara el periodo (%)', to_char(v_inicio, 'DD/MM/YYYY') using errcode = 'SGV04';
  end if;
  if v_cierre is not null and p_fecha > v_cierre then
    raise exception 'Ese día es después del cierre de evaluaciones (%)', to_char(v_cierre, 'DD/MM/YYYY') using errcode = 'SGV04';
  end if;
  if not sigae.es_dia_de_clase(v_act.dias, p_fecha) then
    raise exception 'Ese día no hay clase: la actividad es %', v_act.dias using errcode = 'SGV04';
  end if;
  if jsonb_typeof(p_lista) is distinct from 'array' or jsonb_array_length(p_lista) = 0 then
    raise exception 'La lista está vacía' using errcode = 'SGV01';
  end if;

  for v_fila in select * from jsonb_array_elements(p_lista) loop
    v_id := (v_fila ->> 'id_inscripcion')::integer;
    if not exists (select 1 from sigae.inscripcion i
                    where i.id_inscripcion = v_id and i.id_actividad = p_id_actividad and i.estado = 'Activa') then
      raise exception 'Hay alumnos que no pertenecen a esta actividad' using errcode = 'SGV02';
    end if;
    if exists (select 1 from sigae.inscripcion i
                where i.id_inscripcion = v_id
                  and (i.fecha_registro at time zone sigae.zona_horaria())::date > p_fecha) then
      raise exception 'Hay alumnos que todavía no estaban inscritos ese día' using errcode = 'SGV02';
    end if;
    insert into sigae.asistencia_clase (id_inscripcion, fecha, presente, registrado_por)
    values (v_id, p_fecha, coalesce((v_fila ->> 'presente')::boolean, false), v_usuario)
    on conflict on constraint asistencia_clase_unica do update
       set presente = excluded.presente, registrado_por = excluded.registrado_por, registrado_en = now();
  end loop;

  for v_fila in select * from jsonb_array_elements(p_lista) loop
    v_id := (v_fila ->> 'id_inscripcion')::integer;
    v_pct := coalesce(sigae.porcentaje_por_lista(v_id), 0);
    select av.evidencia_cumplida into v_evid from sigae.avance_academico av where av.id_inscripcion = v_id;
    begin
      select * into v_res from sigae.guardar_metricas(v_id, v_pct, coalesce(v_evid, false));
      id_inscripcion := v_id; guardado := true; porcentaje_asistencia := v_pct;
      estatus_credito := v_res.estatus_credito; codigo_error := null; mensaje := null;
    exception when others then
      id_inscripcion := v_id; guardado := false; porcentaje_asistencia := v_pct;
      estatus_credito := null; codigo_error := sqlstate; mensaje := sqlerrm;
    end;
    return next;
  end loop;
end;
$$;

-- El docente ya no escribe el porcentaje: solo marca la evidencia.
-- Si el alumno ya tiene listas, su % sale de ellas; si no, se conserva el que tenía.
create function sigae.guardar_evidencias_lote(p_id_actividad integer, p_capturas jsonb)
returns table (id_inscripcion integer, guardado boolean, porcentaje_asistencia numeric,
               estatus_credito sigae.estatus_credito, codigo_error text, mensaje text)
language plpgsql security definer set search_path = '' as $$
declare
  v_fila jsonb;
  v_id   integer;
  v_pct  numeric;
  v_res  record;
begin
  if sigae.id_usuario_actual() is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No eres responsable de esta actividad' using errcode = 'SGA03';
  end if;
  if jsonb_typeof(p_capturas) is distinct from 'array' then
    raise exception 'Se esperaba un arreglo JSON de capturas' using errcode = 'SGV01';
  end if;

  for v_fila in select * from jsonb_array_elements(p_capturas) loop
    v_id := null; v_pct := null;
    begin
      v_id := (v_fila ->> 'id_inscripcion')::integer;
      if not exists (select 1 from sigae.inscripcion i
                      where i.id_inscripcion = v_id and i.id_actividad = p_id_actividad) then
        raise exception 'El alumno no pertenece a esta actividad' using errcode = 'SGV02';
      end if;
      select coalesce(sigae.porcentaje_por_lista(v_id), av.porcentaje_asistencia) into v_pct
        from sigae.avance_academico av where av.id_inscripcion = v_id;
      select * into v_res
        from sigae.guardar_metricas(v_id, v_pct, (v_fila ->> 'evidencia_cumplida')::boolean);
      id_inscripcion := v_id; guardado := true; porcentaje_asistencia := v_pct;
      estatus_credito := v_res.estatus_credito; codigo_error := null; mensaje := null;
    exception when others then
      id_inscripcion := v_id; guardado := false; porcentaje_asistencia := v_pct;
      estatus_credito := null; codigo_error := sqlstate; mensaje := sqlerrm;
    end;
    return next;
  end loop;
end;
$$;

-- Lista del grupo con el conteo de clases de cada alumno (cambia el tipo de resultado).
drop function sigae.lista_grupo(integer);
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
  fecha_evaluacion      timestamptz,
  clases                integer,
  asistencias           integer)
language plpgsql stable security definer set search_path = '' as $$
begin
  if sigae.id_usuario_actual() is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No tienes permiso para consultar la lista de este grupo' using errcode = 'SGA03';
  end if;
  return query
  select i.id_inscripcion, u.id_usuario, u.matricula::text, u.nombre::text, i.estado,
         av.porcentaje_asistencia, av.evidencia_cumplida, av.estatus_credito, av.fecha_evaluacion,
         (select count(*)::integer from sigae.asistencia_clase ac
           where ac.id_inscripcion = i.id_inscripcion
             and ac.fecha >= (i.fecha_registro at time zone sigae.zona_horaria())::date),
         (select count(*)::integer from sigae.asistencia_clase ac
           where ac.id_inscripcion = i.id_inscripcion and ac.presente
             and ac.fecha >= (i.fecha_registro at time zone sigae.zona_horaria())::date)
    from sigae.inscripcion i
    join sigae.usuario u           on u.id_usuario = i.id_alumno
    join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
   where i.id_actividad = p_id_actividad
     and i.estado in ('Activa', 'Evaluada')
   order by u.nombre;
end;
$$;

-- ============================================================ permisos
-- Nadie escribe ya un porcentaje directamente: estas dos solo se usan dentro de otras funciones.
revoke execute on function sigae.guardar_metricas(integer, numeric, boolean) from public, anon, authenticated;
revoke execute on function sigae.guardar_metricas_lote(jsonb) from public, anon, authenticated;

revoke all on function sigae.dar_de_baja(integer, text) from public, anon;
revoke all on function sigae.mis_inscripciones() from public, anon;
revoke all on function sigae.desactivar_actividad(integer) from public, anon;
revoke all on function sigae.tg_actividad_inactiva_sin_inscritos() from public, anon, authenticated;
revoke all on function sigae.es_dia_de_clase(text, date) from public, anon;
revoke all on function sigae.porcentaje_por_lista(integer) from public, anon, authenticated;
revoke all on function sigae.guardar_evidencias_lote(integer, jsonb) from public, anon;
revoke all on function sigae.lista_grupo(integer) from public, anon;

grant execute on function sigae.dar_de_baja(integer, text) to authenticated;
grant execute on function sigae.mis_inscripciones() to authenticated;
grant execute on function sigae.desactivar_actividad(integer) to authenticated;
grant execute on function sigae.es_dia_de_clase(text, date) to authenticated;
grant execute on function sigae.guardar_evidencias_lote(integer, jsonb) to authenticated;
grant execute on function sigae.lista_grupo(integer) to authenticated;
