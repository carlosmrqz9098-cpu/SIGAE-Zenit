-- Migración 20261030220217 · auditoria
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 006 · Auditoría y trazabilidad (RNF-012)
create function sigae.tg_auditar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old     jsonb;
  v_new     jsonb;
  v_uid     uuid := auth.uid();
  v_usuario integer;
  v_pk      text := tg_argv[0];
begin
  if tg_op in ('UPDATE', 'DELETE') then v_old := to_jsonb(old); end if;
  if tg_op in ('INSERT', 'UPDATE') then v_new := to_jsonb(new); end if;

  if tg_op = 'UPDATE' then
    select jsonb_object_agg(o.key, o.value) into v_old
      from jsonb_each(to_jsonb(old)) o
     where o.value is distinct from to_jsonb(new) -> o.key;
    select jsonb_object_agg(n.key, n.value) into v_new
      from jsonb_each(to_jsonb(new)) n
     where n.value is distinct from to_jsonb(old) -> n.key;
    if v_new is null then
      return null;
    end if;
  end if;

  if v_uid is not null then
    select u.id_usuario into v_usuario from sigae.usuario u where u.id_auth = v_uid;
  end if;

  insert into sigae.bitacora (id_usuario, id_auth, origen, operacion, entidad,
                              id_registro, valores_anteriores, valores_nuevos)
  values (v_usuario, v_uid,
          case when v_uid is null then 'sistema' else 'usuario' end,
          tg_op, tg_table_name,
          coalesce(to_jsonb(new), to_jsonb(old)) ->> v_pk,
          v_old, v_new);
  return null;
end;
$$;

create trigger auditar after insert or update or delete on sigae.usuario
  for each row execute function sigae.tg_auditar('id_usuario');
create trigger auditar after insert or update or delete on sigae.periodo
  for each row execute function sigae.tg_auditar('id_periodo');
create trigger auditar after insert or update or delete on sigae.aula
  for each row execute function sigae.tg_auditar('id_aula');
create trigger auditar after insert or update or delete on sigae.actividad
  for each row execute function sigae.tg_auditar('id_actividad');
create trigger auditar after insert or update or delete on sigae.inscripcion
  for each row execute function sigae.tg_auditar('id_inscripcion');
create trigger auditar after insert or update or delete on sigae.avance_academico
  for each row execute function sigae.tg_auditar('id_inscripcion');
create trigger auditar after insert or update or delete on sigae.material
  for each row execute function sigae.tg_auditar('id_material');
create trigger auditar after insert or update or delete on sigae.parametro_sistema
  for each row execute function sigae.tg_auditar('clave');

create function sigae.tg_solo_insercion()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'La tabla % es un historial: no admite % ', tg_table_name, tg_op
    using errcode = 'SGC05';
end;
$$;

create trigger solo_insercion before update or delete on sigae.bitacora
  for each row execute function sigae.tg_solo_insercion();
create trigger solo_insercion_truncate before truncate on sigae.bitacora
  for each statement execute function sigae.tg_solo_insercion();
create trigger solo_insercion before update or delete on sigae.ejecucion_tarea
  for each row execute function sigae.tg_solo_insercion();
create trigger solo_insercion_truncate before truncate on sigae.ejecucion_tarea
  for each statement execute function sigae.tg_solo_insercion();
