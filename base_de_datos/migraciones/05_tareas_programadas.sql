-- Migración 20261030220213 · tareas_programadas
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 005 · Tareas programadas (MOD-006)
create function sigae.registrar_ejecucion(
  p_tarea     text,
  p_resultado text,
  p_inicio    timestamptz,
  p_detalle   jsonb default null,
  p_error     text  default null)
returns bigint
language sql
security definer
set search_path = ''
as $$
  insert into sigae.ejecucion_tarea (tarea, inicio, resultado, detalle, error)
  values (p_tarea, p_inicio, p_resultado, p_detalle, p_error)
  returning id_ejecucion
$$;

create function sigae.tarea_abrir_cerrar_periodos(p_ahora timestamptz default now())
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inicio     timestamptz := clock_timestamp();
  v_cerrados   integer[];
  v_vencidos   integer[];
  v_activados  integer[];
  v_promovidas integer[];
  v_detalle    jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('sigae.tarea_abrir_cerrar_periodos')) then
    return jsonb_build_object('resultado', 'Omitida', 'motivo', 'Otra ejecución está en curso');
  end if;

  begin
    with x as (
      update sigae.periodo p
         set estado = 'Cerrado', fecha_cierre_real = p_ahora
       where p.estado = 'Activo' and p.fecha_hora_fin <= p_ahora
      returning p.id_periodo)
    select coalesce(array_agg(id_periodo order by id_periodo), '{}') into v_cerrados from x;

    with x as (
      update sigae.periodo p
         set estado = 'Cerrado', fecha_cierre_real = p_ahora
       where p.estado = 'Programado' and p.fecha_hora_fin <= p_ahora
      returning p.id_periodo)
    select coalesce(array_agg(id_periodo order by id_periodo), '{}') into v_vencidos from x;

    with x as (
      update sigae.periodo p
         set estado = 'Activo', fecha_activacion = p_ahora
       where p.estado = 'Programado'
         and p.fecha_hora_inicio <= p_ahora and p_ahora < p.fecha_hora_fin
      returning p.id_periodo)
    select coalesce(array_agg(id_periodo order by id_periodo), '{}') into v_activados from x;

    with x as (
      update sigae.actividad a
         set estado = 'Activa'
        from sigae.periodo p
       where p.id_periodo = a.id_periodo
         and p.estado = 'Activo'
         and a.estado = 'Borrador'
      returning a.id_actividad)
    select coalesce(array_agg(id_actividad order by id_actividad), '{}') into v_promovidas from x;

    v_detalle := jsonb_build_object(
      'periodos_cerrados',            to_jsonb(v_cerrados),
      'periodos_vencidos_sin_activar', to_jsonb(v_vencidos),
      'periodos_activados',           to_jsonb(v_activados),
      'actividades_activadas',        to_jsonb(v_promovidas),
      'hora_referencia',              p_ahora);

    if cardinality(v_cerrados) + cardinality(v_vencidos)
       + cardinality(v_activados) + cardinality(v_promovidas) > 0 then
      perform sigae.registrar_ejecucion('abrir_cerrar_periodos', 'Exitosa', v_inicio, v_detalle);
      return v_detalle || jsonb_build_object('resultado', 'Exitosa');
    end if;
    return v_detalle || jsonb_build_object('resultado', 'Sin cambios');

  exception when others then
    perform sigae.registrar_ejecucion('abrir_cerrar_periodos', 'Fallida', v_inicio,
                                      jsonb_build_object('hora_referencia', p_ahora), sqlerrm);
    return jsonb_build_object('resultado', 'Fallida', 'error', sqlerrm);
  end;
end;
$$;
comment on function sigae.tarea_abrir_cerrar_periodos(timestamptz) is
  'RF-008 · Ejecutar cada minuto. Idempotente. p_ahora solo debe usarse en pruebas.';

create function sigae.tarea_cerrar_actividades(
  p_hoy date default (now() at time zone 'America/Mexico_City')::date)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inicio        timestamptz := clock_timestamp();
  v_fecha         date;
  v_corte         timestamptz;
  v_minimo        numeric;
  v_act           record;
  v_cerradas      integer[] := '{}';
  v_omitidas      integer;
  v_acreditados   integer := 0;
  v_no_acred      integer := 0;
  v_evaluadas     integer := 0;
  v_n             integer;
  v_detalle       jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('sigae.tarea_cerrar_actividades')) then
    return jsonb_build_object('resultado', 'Omitida', 'motivo', 'Otra ejecución está en curso');
  end if;

  begin
    v_fecha := sigae.param_fecha_cierre_evaluaciones();

    if v_fecha is null or p_hoy < v_fecha then
      v_detalle := jsonb_build_object(
        'motivo', case when v_fecha is null then 'No hay fecha de cierre de evaluaciones configurada'
                       else 'Aún no llega la fecha de cierre' end,
        'fecha_cierre_evaluaciones', v_fecha, 'hoy', p_hoy);
      perform sigae.registrar_ejecucion('cerrar_actividades', 'Sin cambios', v_inicio, v_detalle);
      return v_detalle || jsonb_build_object('resultado', 'Sin cambios');
    end if;

    v_corte  := v_fecha::timestamp at time zone sigae.zona_horaria();
    v_minimo := sigae.param_asistencia_minima();

    perform set_config('sigae.cierre_evaluaciones', 'on', true);

    for v_act in
      select a.id_actividad
        from sigae.actividad a
        join sigae.periodo p on p.id_periodo = a.id_periodo
       where a.estado in ('Activa', 'Llena')
         and p.estado = 'Cerrado'
         and p.fecha_hora_fin <= v_corte
       order by a.id_actividad
         for update of a
    loop
      perform 1 from sigae.inscripcion i
        where i.id_actividad = v_act.id_actividad and i.estado = 'Activa'
        order by i.id_inscripcion
        for update;

      update sigae.avance_academico av
         set estatus_credito = case
               when sigae.evaluar_credito(av.porcentaje_asistencia, av.evidencia_cumplida, v_minimo) = 'Acreditado'
               then 'Acreditado'::sigae.estatus_credito
               else 'No acreditado'::sigae.estatus_credito end,
             asistencia_minima_aplicada = v_minimo,
             fecha_evaluacion = now()
        from sigae.inscripcion i
       where i.id_inscripcion = av.id_inscripcion
         and i.id_actividad = v_act.id_actividad
         and i.estado = 'Activa'
         and av.estatus_credito = 'Pendiente';

      update sigae.inscripcion i
         set estado = 'Evaluada'
       where i.id_actividad = v_act.id_actividad and i.estado = 'Activa';
      get diagnostics v_n = row_count;
      v_evaluadas := v_evaluadas + v_n;

      update sigae.actividad a set estado = 'Cerrada' where a.id_actividad = v_act.id_actividad;
      v_cerradas := v_cerradas || v_act.id_actividad;
    end loop;

    perform set_config('sigae.cierre_evaluaciones', 'off', true);

    select count(*) filter (where av.estatus_credito = 'Acreditado'),
           count(*) filter (where av.estatus_credito = 'No acreditado')
      into v_acreditados, v_no_acred
      from sigae.avance_academico av
      join sigae.inscripcion i on i.id_inscripcion = av.id_inscripcion
     where i.id_actividad = any (v_cerradas);

    select count(*) into v_omitidas
      from sigae.actividad a
      join sigae.periodo p on p.id_periodo = a.id_periodo
     where a.estado in ('Activa', 'Llena') and p.estado <> 'Cerrado';

    v_detalle := jsonb_build_object(
      'fecha_cierre_evaluaciones', v_fecha,
      'asistencia_minima', v_minimo,
      'actividades_cerradas', to_jsonb(v_cerradas),
      'inscripciones_evaluadas', v_evaluadas,
      'acreditados', v_acreditados,
      'no_acreditados', v_no_acred,
      'actividades_con_periodo_abierto', v_omitidas);

    perform sigae.registrar_ejecucion('cerrar_actividades',
              case when cardinality(v_cerradas) > 0 then 'Exitosa' else 'Sin cambios' end,
              v_inicio, v_detalle);
    return v_detalle || jsonb_build_object(
      'resultado', case when cardinality(v_cerradas) > 0 then 'Exitosa' else 'Sin cambios' end);

  exception when others then
    perform set_config('sigae.cierre_evaluaciones', 'off', true);
    perform sigae.registrar_ejecucion('cerrar_actividades', 'Fallida', v_inicio,
                                      jsonb_build_object('hoy', p_hoy), sqlerrm);
    return jsonb_build_object('resultado', 'Fallida', 'error', sqlerrm);
  end;
end;
$$;
comment on function sigae.tarea_cerrar_actividades(date) is
  'RF-009 · Ejecutar diario a las 00:05 America/Mexico_City. Idempotente. p_hoy solo debe usarse en pruebas.';
