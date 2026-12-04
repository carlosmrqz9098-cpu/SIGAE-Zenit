-- Migración 20261125005327 · 12_ajustes_exposicion
-- Aplicada en Supabase (esquema sigae)

-- 1) Al capturar: si no cumple, queda 'No acreditado' (ya no se queda en Pendiente).
create or replace function sigae.evaluar_credito(p_asistencia numeric, p_evidencia boolean, p_minimo numeric)
 returns sigae.estatus_credito language sql immutable set search_path to '' as $$
  select case when p_asistencia >= p_minimo and p_evidencia then 'Acreditado'::sigae.estatus_credito
              else 'No acreditado'::sigae.estatus_credito end
$$;

-- El cierre vuelve a evaluar todo lo que no esté acreditado con el mínimo vigente.
do $$
declare d text;
begin
  d := pg_get_functiondef('sigae.tarea_cerrar_actividades(date)'::regprocedure);
  if position($q$and av.estatus_credito = 'Pendiente';$q$ in d) = 0 then
    raise exception 'No se encontró la condición a cambiar en tarea_cerrar_actividades';
  end if;
  d := replace(d, $q$and av.estatus_credito = 'Pendiente';$q$, $q$and av.estatus_credito <> 'Acreditado';$q$);
  execute d;
end $$;

-- Capturas que ya existían y quedaron en Pendiente sin cumplir.
select set_config('sigae.cierre_evaluaciones', 'on', true);
update sigae.avance_academico av
   set estatus_credito = 'No acreditado'
  from sigae.inscripcion i
 where i.id_inscripcion = av.id_inscripcion and i.estado = 'Activa'
   and av.estatus_credito = 'Pendiente' and av.fecha_captura is not null;
select set_config('sigae.cierre_evaluaciones', 'off', true);

-- 2) Eliminar: cualquier actividad sin inscripciones (en cualquier estado).
create or replace function sigae.tg_actividad_eliminar()
 returns trigger language plpgsql set search_path to '' as $$
begin
  if sigae.tiene_inscripciones(old.id_actividad) then
    raise exception 'No se puede eliminar porque ya tiene inscripciones; desactívala en su lugar'
      using errcode = 'SGC05';
  end if;
  return old;
end;
$$;

-- 3) Reactivar una actividad desactivada si su periodo no ha cerrado.
create or replace function sigae.reactivar_actividad(p_id_actividad integer)
 returns table(id_actividad integer, estado sigae.estado_actividad)
 language plpgsql security definer set search_path to '' as $$
declare
  v_estado  sigae.estado_actividad;
  v_periodo sigae.estado_periodo;
begin
  if sigae.rol_actual() is null or sigae.rol_actual() not in ('Administrador', 'Personal') then
    raise exception 'Solo el Administrador o el Personal pueden reactivar actividades' using errcode = 'SGA03';
  end if;

  select a.estado, p.estado into v_estado, v_periodo
    from sigae.actividad a join sigae.periodo p on p.id_periodo = a.id_periodo
   where a.id_actividad = p_id_actividad
     for update of a;
  if not found then
    raise exception 'La actividad no existe' using errcode = 'SGN04';
  end if;
  if v_estado <> 'Inactiva' then
    raise exception 'Solo se pueden reactivar actividades desactivadas' using errcode = 'SGC05';
  end if;
  if v_periodo = 'Cerrado' then
    raise exception 'El periodo de la actividad ya cerró; no se puede reactivar' using errcode = 'SGC05';
  end if;

  -- Corre como dueño de la función: el disparador permite el cambio y recalcula Activa/Llena.
  update sigae.actividad a
     set estado = case when v_periodo = 'Activo' then 'Activa'::sigae.estado_actividad
                       else 'Borrador'::sigae.estado_actividad end
   where a.id_actividad = p_id_actividad;

  return query select a.id_actividad, a.estado from sigae.actividad a where a.id_actividad = p_id_actividad;
end;
$$;
revoke all on function sigae.reactivar_actividad(integer) from public, anon;
grant execute on function sigae.reactivar_actividad(integer) to authenticated;
