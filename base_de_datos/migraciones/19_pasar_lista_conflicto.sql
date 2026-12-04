-- Migración 20261201054817 · 18_pasar_lista_conflicto
-- Aplicada en Supabase (esquema sigae)

create or replace function sigae.pasar_lista(p_id_actividad integer, p_fecha date, p_lista jsonb)
returns table(id_inscripcion integer, guardado boolean, porcentaje_asistencia numeric,
              estatus_credito sigae.estatus_credito, codigo_error text, mensaje text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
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
    insert into sigae.asistencia_clase (id_inscripcion, fecha, presente, registrado_por)
    values (v_id, p_fecha, coalesce((v_fila ->> 'presente')::boolean, false), v_usuario)
    on conflict on constraint asistencia_clase_unica do update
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
revoke all on function sigae.pasar_lista(integer, date, jsonb) from public, anon;
grant execute on function sigae.pasar_lista(integer, date, jsonb) to authenticated;
