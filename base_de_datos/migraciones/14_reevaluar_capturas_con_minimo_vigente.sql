-- Migración 20261125041025 · 13_reevaluar_capturas_con_minimo_vigente
-- Aplicada en Supabase (esquema sigae)

-- Corrige la migración 12: las capturas que estaban Pendiente se reevalúan con el mínimo vigente
-- (antes se pasaron directo a No acreditado).
select set_config('sigae.cierre_evaluaciones', 'on', true);
update sigae.avance_academico av
   set estatus_credito = sigae.evaluar_credito(av.porcentaje_asistencia, av.evidencia_cumplida, sigae.param_asistencia_minima()),
       asistencia_minima_aplicada = sigae.param_asistencia_minima()
  from sigae.inscripcion i
 where i.id_inscripcion = av.id_inscripcion and i.estado = 'Activa'
   and av.fecha_captura is not null and av.estatus_credito = 'No acreditado';
select set_config('sigae.cierre_evaluaciones', 'off', true);
