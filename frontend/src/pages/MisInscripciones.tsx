import { TiraDias } from "../components/Horario";
import { Icono } from "../components/Icono";
import { CajaError, Cargando, Encabezado, EstadoCredito, Importante, Vacio } from "../components/ui";
import { Enlace } from "../lib/router";
import type { MiInscripcion } from "../lib/tipos";
import { useCarga } from "../lib/useCarga";

const cerrada = (i: MiInscripcion) => i.estado_inscripcion === "Evaluada";

/** Qué le falta al alumno, en palabras. Solo informa; el estatus lo calcula el sistema. */
function siguientePaso(i: MiInscripcion) {
  if (cerrada(i)) {
    return i.estatus_credito === "Acreditado"
      ? "¡Listo! La actividad cerró y tu crédito quedó acreditado. Ya puedes descargar tu constancia."
      : null;
  }
  const quien = i.responsable ?? "tu responsable";
  if (i.estatus_credito === "Acreditado")
    return "Vas acreditado, pero es preliminar: sigue asistiendo. Tu constancia estará disponible al cierre de la actividad.";
  if (i.porcentaje_asistencia === null && i.evidencia_cumplida === null)
    return `${quien} todavía no pasa lista ni registra tu evidencia.`;
  if (!i.evidencia_cumplida) return `Entrega tu evidencia a ${quien}; se registra en el sistema cuando la recibe.`;
  return "Sigue asistiendo: tu asistencia se calcula con el pase de lista y el crédito queda definitivo al cerrar la actividad.";
}

function Progreso({ i }: { i: MiInscripcion }) {
  const asistencia = i.porcentaje_asistencia;
  const paso = siguientePaso(i);
  return (
    <>
      <div className="progreso">
        <div className="progreso-item">
          <span>Asistencia</span>
          {asistencia === null ? <em>Sin lista</em> : (
            <>
              <span className="progreso-barra"><span style={{ width: `${Math.min(Number(asistencia), 100)}%` }} /></span>
              <strong>{Number(asistencia).toFixed(0)}%</strong>
            </>
          )}
        </div>
        <div className="progreso-item">
          <span>Evidencia</span>
          {i.evidencia_cumplida === null ? <em>Sin capturar</em> : i.evidencia_cumplida ? <strong className="ok">Entregada</strong> : <strong className="no">No entregada</strong>}
        </div>
      </div>
      {paso && <p className="progreso-ayuda">{paso}</p>}
    </>
  );
}

/** Frase del crédito: mientras la actividad no cierra, todo es preliminar. */
function detalleCredito(i: MiInscripcion) {
  if (cerrada(i)) return undefined;
  if (i.estatus_credito === "Acreditado") return "Vas acreditado (preliminar)";
  if (i.estatus_credito === "No acreditado") return "Por ahora no cumples; aún puedes mejorar";
  return undefined;
}

export function MisInscripciones() {
  const { datos, error, cargando, recargar } = useCarga<MiInscripcion[]>("/api/inscripciones");

  return (
    <>
      <Encabezado titulo="Mis inscripciones" />
      <Importante titulo="Para ganar tu crédito">
        Cumple la <strong>asistencia mínima</strong> y entrega tu <strong>evidencia</strong> al responsable. El sistema lo marca solo.
        Una vez inscrito debes terminar la actividad; si tienes un caso especial, acude a Servicios Extra-Escolares.
      </Importante>
      {cargando && !datos && <Cargando />}
      {error && <CajaError mensaje={error} reintentar={recargar} />}
      {datos && datos.length === 0 && (
        <Vacio titulo="Todavía no tienes inscripciones" texto="Revisa el catálogo y elige una actividad."
          accion={<Enlace a="/catalogo" className="btn btn-principal">Ir al catálogo</Enlace>} />
      )}

      <div className="inscripciones">
        {(datos ?? []).map((i) => (
          <article key={i.id_inscripcion} className="inscripcion">
            <div className="inscripcion-cabeza">
              <div>
                <h2>{i.actividad}</h2>
                <p className="texto-suave">{i.aula}{i.ubicacion ? `, ${i.ubicacion}` : ""}{i.responsable ? ` · ${i.responsable}` : ""}</p>
              </div>
              <div className="credito">
                <span>Mi crédito</span>
                <EstadoCredito para="alumno" valor={i.estatus_credito} detalle={detalleCredito(i)} />
              </div>
            </div>
            <TiraDias dias={i.dias} inicio={i.hora_inicio} fin={i.hora_fin} />
            <Progreso i={i} />
            <div className="inscripcion-acciones">
              <Enlace a={`/actividades/${i.id_actividad}/materiales`} className="btn btn-secundario">
                <Icono nombre="materiales" tam={18} /><span>Materiales</span>
              </Enlace>
              {i.constancia_disponible && (
                <Enlace a={`/constancia/${i.id_inscripcion}`} className="btn btn-principal">
                  <Icono nombre="descargar" tam={18} /><span>Descargar constancia</span>
                </Enlace>
              )}
            </div>
          </article>
        ))}
      </div>
    </>
  );
}
