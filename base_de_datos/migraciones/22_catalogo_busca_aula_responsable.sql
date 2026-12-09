-- Migración 22 · 21_catalogo_busca_aula_responsable
-- Aplicada en Supabase (esquema sigae) el 09/12/2026
--
-- DEF-03: el buscador del catálogo también busca por aula y responsable.
-- La pantalla dice "Buscar por nombre, aula o responsable", pero la función solo comparaba el nombre
-- de la actividad. Se agrega la búsqueda por nombre del aula y del responsable; todo lo demás queda igual.

create or replace function sigae.catalogo(p_busqueda text default null::text)
 returns table(id_actividad integer, nombre text, descripcion text, dias text, hora_inicio time without time zone, hora_fin time without time zone, aula text, ubicacion text, responsable text, cupo_maximo integer, inscritos integer, lugares_disponibles integer, estado sigae.estado_actividad, periodo_abierto boolean, ya_inscrito boolean, dirigida_a text)
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_usuario integer := sigae.id_usuario_actual();
  v_sexo    text;
begin
  if v_usuario is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  select us.sexo into v_sexo from sigae.usuario us where us.id_usuario = v_usuario and us.rol = 'Alumno';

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
                    and i2.id_alumno = v_usuario and i2.estado = 'Activa'),
         a.dirigida_a::text
    from sigae.actividad a
    join sigae.periodo p  on p.id_periodo = a.id_periodo
    join sigae.aula au    on au.id_aula = a.id_aula
    join sigae.usuario u  on u.id_usuario = a.id_responsable
    left join lateral (
      select count(*) as inscritos
        from sigae.inscripcion i
       where i.id_actividad = a.id_actividad and i.estado = 'Activa') c on true
   where a.estado in ('Activa', 'Llena')
     and (p_busqueda is null
          or a.nombre  ilike '%' || p_busqueda || '%'
          or au.nombre ilike '%' || p_busqueda || '%'
          or u.nombre  ilike '%' || p_busqueda || '%')
     and (v_sexo is null or a.dirigida_a = 'Mixta'
          or (a.dirigida_a = 'Varonil' and v_sexo = 'Hombre')
          or (a.dirigida_a = 'Femenil' and v_sexo = 'Mujer'))
   order by a.nombre;
end;
$function$;
