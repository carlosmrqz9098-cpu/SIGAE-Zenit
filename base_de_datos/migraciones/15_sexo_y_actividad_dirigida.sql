-- Migración 20261126024141 · 14_sexo_y_actividad_dirigida
-- Aplicada en Supabase (esquema sigae)

-- Sexo del alumno y a quién va dirigida cada actividad (Mixta / Varonil / Femenil)
alter table sigae.usuario add column if not exists sexo text
  constraint usuario_sexo_valido check (sexo in ('Hombre', 'Mujer'));
comment on column sigae.usuario.sexo is 'Hombre o Mujer. Lo indica el alumno al registrarse (o la primera vez que entra). Sirve para actividades varoniles/femeniles.';

alter table sigae.actividad add column if not exists dirigida_a text not null default 'Mixta'
  constraint actividad_dirigida_a_valida check (dirigida_a in ('Mixta', 'Varonil', 'Femenil'));
comment on column sigae.actividad.dirigida_a is 'Mixta (todos), Varonil (solo hombres) o Femenil (solo mujeres).';

-- Las actividades que ya existen se marcan según su nombre
update sigae.actividad set dirigida_a = 'Femenil' where nombre ~* 'femenil' and dirigida_a = 'Mixta';
update sigae.actividad set dirigida_a = 'Varonil' where nombre ~* 'varonil' and dirigida_a = 'Mixta';

-- El alumno indica su sexo una sola vez (si ya lo tiene, solo el admin lo cambia)
create or replace function sigae.poner_mi_sexo(p_sexo text)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_usuario integer := sigae.id_usuario_actual();
begin
  if v_usuario is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if p_sexo not in ('Hombre', 'Mujer') then
    raise exception 'Elige Hombre o Mujer' using errcode = 'SGV01';
  end if;
  update sigae.usuario set sexo = p_sexo where id_usuario = v_usuario and sexo is null;
  if not found then
    raise exception 'Ya indicaste tu sexo. Si está mal, pide a Servicios Extra-Escolares que lo corrija' using errcode = 'SGC09';
  end if;
end;
$function$;
revoke all on function sigae.poner_mi_sexo(text) from public;
grant execute on function sigae.poner_mi_sexo(text) to authenticated;

-- Inscribir: además revisa que la actividad sea para el sexo del alumno
create or replace function sigae.inscribir(p_id_actividad integer)
 returns table(id_inscripcion integer, estado_actividad sigae.estado_actividad, lugares_disponibles integer)
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_alumno       integer := sigae.id_usuario_actual();
  v_act          record;
  v_id_insc      integer;
  v_estado_insc  sigae.estado_inscripcion;
  v_inscritos    integer;
  v_sexo         text;
begin
  if v_alumno is null then
    raise exception 'Inicia sesión con una cuenta activa' using errcode = 'SGA01';
  end if;
  if sigae.rol_actual() <> 'Alumno' then
    raise exception 'Solo los alumnos pueden inscribirse en actividades' using errcode = 'SGA03';
  end if;

  -- Bloqueo por alumno: si da clic en dos actividades a la vez, las peticiones se forman en fila.
  select u.sexo into v_sexo from sigae.usuario u where u.id_usuario = v_alumno for update;

  select a.id_actividad, a.id_periodo, a.estado, a.cupo_maximo, a.dirigida_a,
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

  -- Varonil solo hombres, Femenil solo mujeres
  if v_act.dirigida_a <> 'Mixta' then
    if v_sexo is null then
      raise exception 'Antes de inscribirte indica si eres hombre o mujer' using errcode = 'SGC08';
    elsif (v_act.dirigida_a = 'Varonil' and v_sexo <> 'Hombre')
       or (v_act.dirigida_a = 'Femenil' and v_sexo <> 'Mujer') then
      raise exception 'Esta actividad es %', case v_act.dirigida_a when 'Varonil' then 'solo para hombres' else 'solo para mujeres' end
        using errcode = 'SGC07';
    end if;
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
