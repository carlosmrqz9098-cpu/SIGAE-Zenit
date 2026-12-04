-- Migración 20261201054753 · 17_asistencia_por_dia_y_constancia
-- Aplicada en Supabase (esquema sigae)

-- Asistencia por día: el docente pasa lista y el % se calcula solo.
create table sigae.asistencia_clase (
  id_asistencia  integer generated always as identity primary key,
  id_inscripcion integer not null references sigae.inscripcion(id_inscripcion) on delete cascade,
  fecha          date    not null,
  presente       boolean not null,
  registrado_por integer references sigae.usuario(id_usuario),
  registrado_en  timestamptz not null default now(),
  constraint asistencia_clase_unica unique (id_inscripcion, fecha)
);
create index asistencia_clase_fecha_idx on sigae.asistencia_clase (fecha);
alter table sigae.asistencia_clase enable row level security;
-- Sin políticas ni permisos directos: solo se usa a través de las funciones de abajo.
revoke all on sigae.asistencia_clase from anon, authenticated;

-- Lista para pasar asistencia de un día, con el acumulado de cada alumno.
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
         (select count(*)::integer from sigae.asistencia_clase ac where ac.id_inscripcion = i.id_inscripcion),
         (select count(*)::integer from sigae.asistencia_clase ac where ac.id_inscripcion = i.id_inscripcion and ac.presente)
    from sigae.inscripcion i
    join sigae.usuario u on u.id_usuario = i.id_alumno
   where i.id_actividad = p_id_actividad and i.estado = 'Activa'
   order by u.nombre;
end;
$$;

-- Días en que ya se pasó lista en la actividad.
create or replace function sigae.dias_asistencia(p_id_actividad integer)
returns table(fecha date, presentes integer, faltas integer)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No eres responsable de esta actividad' using errcode = 'SGA03';
  end if;
  return query
  select ac.fecha, count(*) filter (where ac.presente)::integer, count(*) filter (where not ac.presente)::integer
    from sigae.asistencia_clase ac
    join sigae.inscripcion i on i.id_inscripcion = ac.id_inscripcion
   where i.id_actividad = p_id_actividad
   group by ac.fecha
   order by ac.fecha desc;
end;
$$;

-- Guarda la lista de un día y recalcula el % de asistencia de cada alumno.
-- El crédito se vuelve a evaluar con guardar_metricas, como cuando el docente captura a mano.
create or replace function sigae.pasar_lista(p_id_actividad integer, p_fecha date, p_lista jsonb)
returns table(id_inscripcion integer, guardado boolean, porcentaje_asistencia numeric,
              estatus_credito sigae.estatus_credito, codigo_error text, mensaje text)
language plpgsql security definer set search_path = '' as $$
declare
  v_usuario integer := sigae.id_usuario_actual();
  v_estado  sigae.estado_actividad;
  v_hoy     date := (now() at time zone sigae.zona_horaria())::date;
  v_fila    jsonb;
  v_id      integer;
  v_pct     numeric;
  v_evid    boolean;
  v_res     record;
begin
  if not sigae.puede_gestionar_actividad(p_id_actividad) then
    raise exception 'No eres responsable de esta actividad' using errcode = 'SGA03';
  end if;
  select a.estado into v_estado from sigae.actividad a where a.id_actividad = p_id_actividad;
  if v_estado not in ('Activa', 'Llena') then
    raise exception 'Solo se puede pasar lista en actividades activas' using errcode = 'SGC10';
  end if;
  if p_fecha is null or p_fecha > v_hoy then
    raise exception 'No puedes pasar lista de un día que todavía no llega' using errcode = 'SGV04';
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
    insert into sigae.asistencia_clase as ac (id_inscripcion, fecha, presente, registrado_por)
    values (v_id, p_fecha, coalesce((v_fila ->> 'presente')::boolean, false), v_usuario)
    on conflict (id_inscripcion, fecha) do update
       set presente = excluded.presente, registrado_por = excluded.registrado_por, registrado_en = now();
  end loop;

  for v_fila in select * from jsonb_array_elements(p_lista) loop
    v_id := (v_fila ->> 'id_inscripcion')::integer;
    select round(100.0 * count(*) filter (where ac.presente) / count(*), 2) into v_pct
      from sigae.asistencia_clase ac where ac.id_inscripcion = v_id;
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

-- Datos para la constancia: solo el propio alumno y solo si ya está acreditado.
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
     and av.estatus_credito = 'Acreditado';
  if not found then
    raise exception 'La constancia solo está disponible cuando tu crédito está acreditado' using errcode = 'SGN05';
  end if;
end;
$$;

revoke all on function sigae.lista_asistencia(integer, date) from public, anon;
revoke all on function sigae.dias_asistencia(integer) from public, anon;
revoke all on function sigae.pasar_lista(integer, date, jsonb) from public, anon;
revoke all on function sigae.mi_constancia(integer) from public, anon;
grant execute on function sigae.lista_asistencia(integer, date) to authenticated;
grant execute on function sigae.dias_asistencia(integer) to authenticated;
grant execute on function sigae.pasar_lista(integer, date, jsonb) to authenticated;
grant execute on function sigae.mi_constancia(integer) to authenticated;
