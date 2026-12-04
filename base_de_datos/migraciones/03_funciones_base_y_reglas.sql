-- Migración 20261030220000 · funciones_base_y_reglas
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 003 · Funciones de apoyo y reglas de integridad (triggers)
create function sigae.zona_horaria()
returns text
language sql immutable
set search_path = ''
as $$ select 'America/Mexico_City'::text $$;

create function sigae.id_usuario_actual()
returns integer
language sql stable security definer
set search_path = ''
as $$
  select u.id_usuario
    from sigae.usuario u
   where u.id_auth = auth.uid()
     and u.activo
$$;

create function sigae.rol_actual()
returns sigae.rol_usuario
language sql stable security definer
set search_path = ''
as $$
  select u.rol
    from sigae.usuario u
   where u.id_auth = auth.uid()
     and u.activo
$$;

create function sigae.es_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$ select coalesce(sigae.rol_actual() = 'Administrador', false) $$;

create function sigae.es_personal_o_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$ select coalesce(sigae.rol_actual() in ('Administrador', 'Personal'), false) $$;

create function sigae.es_responsable(p_id_actividad integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
      from sigae.actividad a
     where a.id_actividad = p_id_actividad
       and a.id_responsable = sigae.id_usuario_actual())
$$;

create function sigae.puede_gestionar_actividad(p_id_actividad integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$ select sigae.es_personal_o_admin() or sigae.es_responsable(p_id_actividad) $$;

create function sigae.tiene_inscripcion_valida(p_id_actividad integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
      from sigae.inscripcion i
     where i.id_actividad = p_id_actividad
       and i.id_alumno = sigae.id_usuario_actual()
       and i.estado in ('Activa', 'Evaluada'))
$$;

create function sigae.es_contexto_usuario()
returns boolean
language sql stable
set search_path = ''
as $$ select current_user in ('authenticated', 'anon') $$;

create function sigae.param_asistencia_minima()
returns numeric
language sql stable security definer
set search_path = ''
as $$ select p.valor::numeric from sigae.parametro_sistema p where p.clave = 'asistencia_minima' $$;

create function sigae.param_tamano_maximo_mb()
returns integer
language sql stable security definer
set search_path = ''
as $$ select p.valor::integer from sigae.parametro_sistema p where p.clave = 'tamano_maximo_mb' $$;

create function sigae.param_tamano_maximo_bytes()
returns bigint
language sql stable security definer
set search_path = ''
as $$ select sigae.param_tamano_maximo_mb()::bigint * 1048576 $$;

create function sigae.param_fecha_cierre_evaluaciones()
returns date
language sql stable security definer
set search_path = ''
as $$
  select nullif(p.valor, '')::date
    from sigae.parametro_sistema p
   where p.clave = 'fecha_cierre_evaluaciones'
$$;

create function sigae.evaluar_credito(p_asistencia numeric, p_evidencia boolean, p_minimo numeric)
returns sigae.estatus_credito
language sql immutable
set search_path = ''
as $$
  select case
           when p_asistencia >= p_minimo and p_evidencia then 'Acreditado'::sigae.estatus_credito
           else 'Pendiente'::sigae.estatus_credito
         end
$$;

create function sigae.rol_de_usuario(p_id_usuario integer, out rol sigae.rol_usuario, out activo boolean)
language sql stable security definer
set search_path = ''
as $$ select u.rol, u.activo from sigae.usuario u where u.id_usuario = p_id_usuario $$;

create function sigae.estado_de_periodo(p_id_periodo integer)
returns sigae.estado_periodo
language sql stable security definer
set search_path = ''
as $$ select p.estado from sigae.periodo p where p.id_periodo = p_id_periodo $$;

create function sigae.inscritos_activos(p_id_actividad integer)
returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::integer from sigae.inscripcion i
   where i.id_actividad = p_id_actividad and i.estado = 'Activa'
$$;

create function sigae.tiene_inscripciones(p_id_actividad integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$ select exists (select 1 from sigae.inscripcion i where i.id_actividad = p_id_actividad) $$;

create function sigae.es_responsable_vigente(p_id_usuario integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from sigae.actividad a
                  where a.id_responsable = p_id_usuario
                    and a.estado not in ('Cerrada', 'Inactiva'))
$$;

create function sigae.tg_usuario_reglas()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id_auth is distinct from old.id_auth then
    raise exception 'El identificador de Supabase Auth no se puede modificar'
      using errcode = 'SGV01';
  end if;

  if old.id_auth = auth.uid()
     and (new.rol is distinct from old.rol or new.activo is distinct from old.activo) then
    raise exception 'No puedes cambiar tu propio rol ni desactivar tu propia cuenta'
      using errcode = 'SGA03';
  end if;

  if new.rol is distinct from old.rol
     and new.rol not in ('Docente', 'Alumno')
     and sigae.es_responsable_vigente(old.id_usuario) then
    raise exception 'El usuario es responsable de actividades vigentes; reasígnalas antes de cambiar su rol'
      using errcode = 'SGV01';
  end if;

  new.actualizado_en := now();
  return new;
end;
$$;

create trigger usuario_reglas
  before update on sigae.usuario
  for each row execute function sigae.tg_usuario_reglas();

create function sigae.tg_periodo_reglas()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if sigae.es_contexto_usuario() then
      new.estado := 'Programado';
      new.fecha_activacion := null;
      new.fecha_cierre_real := null;
    end if;
    return new;
  end if;

  if sigae.es_contexto_usuario() then
    if new.estado is distinct from old.estado
       or new.fecha_activacion is distinct from old.fecha_activacion
       or new.fecha_cierre_real is distinct from old.fecha_cierre_real then
      raise exception 'El estado del periodo lo cambia la tarea programada (RF-008)'
        using errcode = 'SGC05';
    end if;
    if old.estado = 'Cerrado' then
      raise exception 'Un periodo cerrado no se puede modificar'
        using errcode = 'SGC05';
    end if;
  end if;
  return new;
end;
$$;

create trigger periodo_reglas
  before insert or update on sigae.periodo
  for each row execute function sigae.tg_periodo_reglas();

create function sigae.tg_actividad_reglas()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_rol            sigae.rol_usuario;
  v_activo         boolean;
  v_estado_periodo sigae.estado_periodo;
  v_inscritos      integer;
begin
  if new.id_responsable is not null
     and (tg_op = 'INSERT' or new.id_responsable is distinct from old.id_responsable) then
    select r.rol, r.activo into v_rol, v_activo from sigae.rol_de_usuario(new.id_responsable) r;
    if v_rol is null or v_rol not in ('Docente', 'Alumno') or not v_activo then
      raise exception 'El responsable debe ser un docente o un alumno con cuenta activa'
        using errcode = 'SGV01';
    end if;
  end if;

  if tg_op = 'INSERT' then
    v_estado_periodo := sigae.estado_de_periodo(new.id_periodo);
    if v_estado_periodo = 'Cerrado' then
      raise exception 'No se pueden registrar actividades en un periodo cerrado'
        using errcode = 'SGC05';
    end if;
    if sigae.es_contexto_usuario() then
      new.estado := case when v_estado_periodo = 'Activo' then 'Activa' else 'Borrador' end;
    end if;
    return new;
  end if;

  if sigae.es_contexto_usuario() then
    if old.estado in ('Cerrada', 'Inactiva') then
      raise exception 'La actividad está %; ya no se puede modificar', lower(old.estado::text)
        using errcode = 'SGC05';
    end if;
    if new.estado is distinct from old.estado and new.estado <> 'Inactiva' then
      raise exception 'Solo se puede desactivar la actividad; los demás estados los asigna el sistema'
        using errcode = 'SGC05';
    end if;
  end if;

  if new.id_periodo is distinct from old.id_periodo
     and sigae.tiene_inscripciones(old.id_actividad) then
    raise exception 'La actividad ya tiene inscripciones; no puede cambiar de periodo'
      using errcode = 'SGC05';
  end if;

  if new.cupo_maximo is distinct from old.cupo_maximo
     or (new.estado in ('Activa', 'Llena') and new.estado is distinct from old.estado) then
    v_inscritos := sigae.inscritos_activos(old.id_actividad);

    if new.cupo_maximo < v_inscritos then
      raise exception 'El cupo no puede ser menor que los inscritos activos (%)', v_inscritos
        using errcode = 'SGV01';
    end if;

    if new.estado in ('Activa', 'Llena') then
      new.estado := case when v_inscritos >= new.cupo_maximo then 'Llena' else 'Activa' end;
    end if;
  end if;

  return new;
end;
$$;

create trigger actividad_reglas
  before insert or update on sigae.actividad
  for each row execute function sigae.tg_actividad_reglas();

create function sigae.tg_actividad_eliminar()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.estado <> 'Borrador' or sigae.tiene_inscripciones(old.id_actividad) then
    raise exception 'Solo se puede eliminar una actividad en Borrador y sin inscripciones; desactívala en su lugar'
      using errcode = 'SGC05';
  end if;
  return old;
end;
$$;

create trigger actividad_eliminar
  before delete on sigae.actividad
  for each row execute function sigae.tg_actividad_eliminar();

create function sigae.tg_inscripcion_reglas()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if (select r.rol from sigae.rol_de_usuario(new.id_alumno) r) is distinct from 'Alumno' then
      raise exception 'Solo un usuario con rol Alumno puede tener inscripciones'
        using errcode = 'SGV01';
    end if;
    return new;
  end if;

  if new.id_actividad is distinct from old.id_actividad
     or new.id_alumno is distinct from old.id_alumno then
    raise exception 'La actividad y el alumno de una inscripción no se modifican'
      using errcode = 'SGV01';
  end if;

  if new.estado is distinct from old.estado and not (
       (old.estado = 'Activa'    and new.estado in ('Cancelada', 'Evaluada'))
    or (old.estado = 'Cancelada' and new.estado = 'Activa')) then
    raise exception 'Transición de inscripción no permitida: % → %', old.estado, new.estado
      using errcode = 'SGC05';
  end if;
  return new;
end;
$$;

create trigger inscripcion_reglas
  before insert or update on sigae.inscripcion
  for each row execute function sigae.tg_inscripcion_reglas();

create function sigae.tg_avance_evaluar()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_estado_insc sigae.estado_inscripcion;
  v_minimo      numeric;
begin
  if coalesce(current_setting('sigae.cierre_evaluaciones', true), 'off') = 'on' then
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.id_inscripcion is distinct from old.id_inscripcion then
      raise exception 'No se puede reasignar el avance a otra inscripción' using errcode = 'SGV01';
    end if;
    select i.estado into v_estado_insc
      from sigae.inscripcion i where i.id_inscripcion = old.id_inscripcion;
    if v_estado_insc = 'Evaluada' then
      raise exception 'La actividad ya fue cerrada; no se pueden capturar métricas (RF-009)'
        using errcode = 'SGC05';
    end if;
  end if;

  if tg_op = 'INSERT'
     or new.porcentaje_asistencia is distinct from old.porcentaje_asistencia
     or new.evidencia_cumplida   is distinct from old.evidencia_cumplida
     or new.fecha_captura        is distinct from old.fecha_captura then
    if tg_op = 'INSERT' and new.porcentaje_asistencia = 0 and not new.evidencia_cumplida then
      new.estatus_credito := 'Pendiente';
      new.fecha_evaluacion := null;
      new.asistencia_minima_aplicada := null;
    else
      v_minimo := sigae.param_asistencia_minima();
      new.estatus_credito := sigae.evaluar_credito(new.porcentaje_asistencia, new.evidencia_cumplida, v_minimo);
      new.asistencia_minima_aplicada := v_minimo;
      new.fecha_evaluacion := now();
    end if;
  else
    new.estatus_credito := old.estatus_credito;
    new.fecha_evaluacion := old.fecha_evaluacion;
    new.asistencia_minima_aplicada := old.asistencia_minima_aplicada;
  end if;
  return new;
end;
$$;

create trigger avance_evaluar
  before insert or update on sigae.avance_academico
  for each row execute function sigae.tg_avance_evaluar();

create function sigae.tg_material_reglas()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_max_mb integer;
begin
  if tg_op = 'UPDATE' then
    raise exception 'Un material no se modifica; para sustituirlo se elimina y se sube de nuevo'
      using errcode = 'SGC05';
  end if;

  v_max_mb := sigae.param_tamano_maximo_mb();
  if new.tamano_bytes > v_max_mb::bigint * 1048576 then
    raise exception 'El archivo es demasiado grande. El máximo permitido es % MB.', v_max_mb
      using errcode = 'SGV01';
  end if;
  new.fecha_carga := now();
  return new;
end;
$$;

create trigger material_reglas
  before insert or update on sigae.material
  for each row execute function sigae.tg_material_reglas();

create function sigae.tg_parametro_validar()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_num numeric;
begin
  if tg_op = 'DELETE' then
    raise exception 'Los parámetros del sistema no se eliminan' using errcode = 'SGC05';
  end if;
  if tg_op = 'UPDATE' and new.clave is distinct from old.clave then
    raise exception 'La clave de un parámetro no se modifica' using errcode = 'SGV01';
  end if;

  new.valor := btrim(new.valor);

  case new.clave
    when 'asistencia_minima' then
      if new.valor !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' then
        raise exception 'La asistencia mínima debe ser un número entre 1 y 100' using errcode = 'SGV01';
      end if;
      v_num := new.valor::numeric;
      if v_num < 1 or v_num > 100 then
        raise exception 'La asistencia mínima debe estar entre 1 %% y 100 %%' using errcode = 'SGV01';
      end if;
    when 'tamano_maximo_mb' then
      if new.valor !~ '^[0-9]{1,2}$' or new.valor::integer not between 1 and 20 then
        raise exception 'El tamaño máximo de archivo debe ser un entero entre 1 y 20 MB' using errcode = 'SGV01';
      end if;
    when 'fecha_cierre_evaluaciones' then
      if new.valor <> '' then
        if new.valor !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception 'La fecha de cierre debe tener el formato AAAA-MM-DD' using errcode = 'SGV01';
        end if;
        begin
          perform new.valor::date;
        exception when others then
          raise exception 'La fecha de cierre de evaluaciones no es válida' using errcode = 'SGV01';
        end;
      end if;
    else
      raise exception 'Parámetro desconocido: %', new.clave using errcode = 'SGV01';
  end case;

  new.actualizado_en := now();
  new.id_usuario_actualiza := sigae.id_usuario_actual();
  return new;
end;
$$;

create trigger parametro_validar
  before insert or update or delete on sigae.parametro_sistema
  for each row execute function sigae.tg_parametro_validar();
