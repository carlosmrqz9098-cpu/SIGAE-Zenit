-- Migración 20261030220354 · seguridad_rls
-- Aplicada en Supabase (esquema sigae)

-- SIGAE · Migración 007 · Permisos y Row Level Security
revoke all on all tables    in schema sigae from public, anon, authenticated;
revoke all on all sequences in schema sigae from public, anon, authenticated;
revoke execute on all functions in schema sigae from public, anon, authenticated;

grant usage on schema sigae to authenticated, service_role;

alter table sigae.usuario           enable row level security;
alter table sigae.periodo           enable row level security;
alter table sigae.aula              enable row level security;
alter table sigae.actividad         enable row level security;
alter table sigae.inscripcion       enable row level security;
alter table sigae.avance_academico  enable row level security;
alter table sigae.material          enable row level security;
alter table sigae.parametro_sistema enable row level security;
alter table sigae.bitacora          enable row level security;
alter table sigae.ejecucion_tarea   enable row level security;
alter table sigae.intento_acceso    enable row level security;

grant select on sigae.usuario, sigae.periodo, sigae.aula, sigae.actividad,
                sigae.inscripcion, sigae.avance_academico, sigae.material,
                sigae.parametro_sistema, sigae.bitacora, sigae.ejecucion_tarea
  to authenticated;

grant insert (id_auth, matricula, nombre, correo, rol, activo) on sigae.usuario to authenticated;
grant update (matricula, nombre, correo, rol, activo)          on sigae.usuario to authenticated;

grant insert (nombre, fecha_hora_inicio, fecha_hora_fin) on sigae.periodo to authenticated;
grant update (nombre, fecha_hora_inicio, fecha_hora_fin) on sigae.periodo to authenticated;

grant insert (nombre, ubicacion, capacidad), update (nombre, ubicacion, capacidad), delete
  on sigae.aula to authenticated;

grant insert (id_periodo, id_aula, id_responsable, nombre, descripcion, dias,
              hora_inicio, hora_fin, cupo_maximo)
  on sigae.actividad to authenticated;
grant update (id_periodo, id_aula, id_responsable, nombre, descripcion, dias,
              hora_inicio, hora_fin, cupo_maximo, estado)
  on sigae.actividad to authenticated;
grant delete on sigae.actividad to authenticated;

grant update (valor, descripcion) on sigae.parametro_sistema to authenticated;

create policy usuario_ver on sigae.usuario for select to authenticated
using (
  id_usuario = (select sigae.id_usuario_actual())
  or (select sigae.es_personal_o_admin())
  or exists (select 1
               from sigae.inscripcion i
               join sigae.actividad a on a.id_actividad = i.id_actividad
              where i.id_alumno = usuario.id_usuario
                and a.id_responsable = (select sigae.id_usuario_actual()))
);
create policy usuario_registrar on sigae.usuario for insert to authenticated
  with check ((select sigae.es_admin()));
create policy usuario_modificar on sigae.usuario for update to authenticated
  using ((select sigae.es_admin())) with check ((select sigae.es_admin()));

create policy periodo_ver on sigae.periodo for select to authenticated
  using ((select sigae.id_usuario_actual()) is not null);
create policy periodo_registrar on sigae.periodo for insert to authenticated
  with check ((select sigae.es_admin()));
create policy periodo_modificar on sigae.periodo for update to authenticated
  using ((select sigae.es_admin())) with check ((select sigae.es_admin()));

create policy aula_ver on sigae.aula for select to authenticated
  using ((select sigae.id_usuario_actual()) is not null);
create policy aula_registrar on sigae.aula for insert to authenticated
  with check ((select sigae.es_admin()));
create policy aula_modificar on sigae.aula for update to authenticated
  using ((select sigae.es_admin())) with check ((select sigae.es_admin()));
create policy aula_eliminar on sigae.aula for delete to authenticated
  using ((select sigae.es_admin()));

create policy actividad_ver on sigae.actividad for select to authenticated
using (
  (select sigae.id_usuario_actual()) is not null
  and (
    (select sigae.es_personal_o_admin())
    or id_responsable = (select sigae.id_usuario_actual())
    or estado in ('Activa', 'Llena')
    or sigae.tiene_inscripcion_valida(id_actividad)
  )
);
create policy actividad_registrar on sigae.actividad for insert to authenticated
  with check ((select sigae.es_personal_o_admin()));
create policy actividad_modificar on sigae.actividad for update to authenticated
  using ((select sigae.es_personal_o_admin())) with check ((select sigae.es_personal_o_admin()));
create policy actividad_eliminar on sigae.actividad for delete to authenticated
  using ((select sigae.es_personal_o_admin()));

create policy inscripcion_ver on sigae.inscripcion for select to authenticated
using (
  id_alumno = (select sigae.id_usuario_actual())
  or sigae.puede_gestionar_actividad(id_actividad)
);

create policy avance_ver on sigae.avance_academico for select to authenticated
using (
  exists (select 1 from sigae.inscripcion i
           where i.id_inscripcion = avance_academico.id_inscripcion
             and (i.id_alumno = (select sigae.id_usuario_actual())
                  or sigae.puede_gestionar_actividad(i.id_actividad)))
);

create policy material_ver on sigae.material for select to authenticated
using (
  sigae.puede_gestionar_actividad(id_actividad)
  or sigae.tiene_inscripcion_valida(id_actividad)
);

create policy parametro_ver on sigae.parametro_sistema for select to authenticated
  using ((select sigae.id_usuario_actual()) is not null);
create policy parametro_modificar on sigae.parametro_sistema for update to authenticated
  using ((select sigae.es_admin())) with check ((select sigae.es_admin()));

create policy bitacora_ver on sigae.bitacora for select to authenticated
  using ((select sigae.es_admin()));
create policy ejecucion_ver on sigae.ejecucion_tarea for select to authenticated
  using ((select sigae.es_admin()));

grant execute on function
  sigae.zona_horaria(),
  sigae.id_usuario_actual(),
  sigae.rol_actual(),
  sigae.es_admin(),
  sigae.es_personal_o_admin(),
  sigae.es_responsable(integer),
  sigae.puede_gestionar_actividad(integer),
  sigae.tiene_inscripcion_valida(integer),
  sigae.es_contexto_usuario(),
  sigae.param_asistencia_minima(),
  sigae.param_tamano_maximo_mb(),
  sigae.param_tamano_maximo_bytes(),
  sigae.param_fecha_cierre_evaluaciones(),
  sigae.evaluar_credito(numeric, boolean, numeric),
  sigae.rol_de_usuario(integer),
  sigae.estado_de_periodo(integer),
  sigae.inscritos_activos(integer),
  sigae.tiene_inscripciones(integer),
  sigae.es_responsable_vigente(integer)
to authenticated, service_role;

grant execute on function
  sigae.inscribir(integer),
  sigae.cancelar_inscripcion(integer),
  sigae.guardar_metricas(integer, numeric, boolean),
  sigae.guardar_metricas_lote(jsonb),
  sigae.registrar_material(integer, text, text, text, bigint),
  sigae.eliminar_material(integer),
  sigae.catalogo(text),
  sigae.mis_inscripciones(),
  sigae.mis_grupos(),
  sigae.lista_grupo(integer)
to authenticated;

grant execute on function
  sigae.tarea_abrir_cerrar_periodos(timestamptz),
  sigae.tarea_cerrar_actividades(date),
  sigae.registrar_ejecucion(text, text, timestamptz, jsonb, text),
  sigae.cuenta_bloqueada(text),
  sigae.registrar_intento_acceso(text, boolean),
  sigae.purgar_intentos_acceso(integer)
to service_role;
