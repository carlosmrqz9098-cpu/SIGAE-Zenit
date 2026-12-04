-- Migración 20261201062241 · 19_constancia_sin_canceladas
-- Aplicada en Supabase (esquema sigae)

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
     and i.estado in ('Activa', 'Evaluada')
     and av.estatus_credito = 'Acreditado';
  if not found then
    raise exception 'La constancia solo está disponible cuando tu crédito está acreditado' using errcode = 'SGN05';
  end if;
end;
$$;
revoke all on function sigae.mi_constancia(integer) from public, anon;
grant execute on function sigae.mi_constancia(integer) to authenticated;
