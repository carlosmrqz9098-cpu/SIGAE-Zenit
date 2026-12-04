-- Migración 20261120205225 · 11_una_actividad_por_periodo
-- Aplicada en Supabase (esquema sigae)

-- Regla nueva: un alumno solo puede tener una actividad (Activa o Evaluada) por periodo.
CREATE OR REPLACE FUNCTION sigae.inscribir(p_id_actividad integer)
 RETURNS TABLE(id_inscripcion integer, estado_actividad sigae.estado_actividad, lugares_disponibles integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  -- Bloqueo por alumno: si da clic en dos actividades a la vez, las peticiones se forman en fila.
  perform 1 from sigae.usuario u where u.id_usuario = v_alumno for update;

  select a.id_actividad, a.id_periodo, a.estado, a.cupo_maximo,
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

  -- Una sola actividad por periodo
  if exists (
    select 1
      from sigae.inscripcion i
      join sigae.actividad a on a.id_actividad = i.id_actividad
     where i.id_alumno = v_alumno
       and a.id_periodo = v_act.id_periodo
       and i.id_actividad <> p_id_actividad
       and i.estado in ('Activa', 'Evaluada')
  ) then
    raise exception 'Ya estás inscrito en otra actividad de este periodo. Solo puedes tomar una por periodo' using errcode = 'SGC06';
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
$function$;
