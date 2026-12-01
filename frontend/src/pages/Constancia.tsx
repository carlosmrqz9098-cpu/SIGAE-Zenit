import { Icono } from "../components/Icono";
import { Boton, CajaError, Cargando } from "../components/ui";
import { Enlace } from "../lib/router";
import { useCarga } from "../lib/useCarga";

interface DatosConstancia {
  folio: string;
  alumno: string;
  matricula: string | null;
  actividad: string;
  periodo: string;
  responsable: string | null;
  porcentaje_asistencia: number | string | null;
  fecha_evaluacion: string | null;
}

const ZONA = "America/Mexico_City";
const fechaLarga = (d: Date) => d.toLocaleDateString("es-MX", { timeZone: ZONA, day: "numeric", month: "long", year: "numeric" });

/** Constancia de crédito acreditado. Se guarda como PDF con "Imprimir → Guardar como PDF". */
export function Constancia({ params }: { params: Record<string, string> }) {
  const { datos, error, cargando, recargar } = useCarga<DatosConstancia>(`/api/inscripciones/${Number(params.id)}/constancia`);

  return (
    <>
      <div className="no-imprimir">
        <Enlace a="/mis-inscripciones" className="regresar">← Mis inscripciones</Enlace>
      </div>
      {cargando && !datos && <Cargando texto="Preparando tu constancia…" />}
      {error && <CajaError mensaje={error} reintentar={recargar} />}
      {datos && (
        <>
          <div className="constancia-acciones no-imprimir">
            <Boton icono="descargar" onClick={() => window.print()}>Descargar PDF</Boton>
            <span className="texto-suave">En la ventana que se abre, elige <strong>Guardar como PDF</strong> como impresora.</span>
          </div>
          <article className="constancia" aria-label="Constancia de crédito acreditado">
            <header className="constancia-cabeza">
              <p className="constancia-inst">Instituto Tecnológico de Pachuca<br />Servicios Extra-Escolares</p>
              <p className="constancia-folio">Folio {datos.folio}</p>
            </header>
            <h1>Constancia de actividad complementaria acreditada</h1>
            <p className="constancia-texto">
              Se hace constar que <strong>{datos.alumno}</strong>
              {datos.matricula ? <>, con número de control <strong>{datos.matricula}</strong>,</> : ","} acreditó la actividad
              extraescolar <strong>{datos.actividad}</strong> en el periodo <strong>{datos.periodo}</strong>.
            </p>
            <dl className="constancia-datos">
              <div><dt>Actividad</dt><dd>{datos.actividad}</dd></div>
              <div><dt>Periodo</dt><dd>{datos.periodo}</dd></div>
              {datos.responsable && <div><dt>Responsable</dt><dd>{datos.responsable}</dd></div>}
              {datos.porcentaje_asistencia !== null && <div><dt>Asistencia</dt><dd>{Number(datos.porcentaje_asistencia)} %</dd></div>}
              {datos.fecha_evaluacion && <div><dt>Fecha de acreditación</dt><dd>{fechaLarga(new Date(datos.fecha_evaluacion))}</dd></div>}
              <div><dt>Fecha de emisión</dt><dd>{fechaLarga(new Date())}</dd></div>
            </dl>
            <p className="constancia-nota">
              <Icono nombre="info" tam={16} /> Comprobante generado por SIGAE con la información registrada por el responsable de la
              actividad. La validación oficial del crédito la realiza Servicios Extra-Escolares con el folio de esta constancia.
            </p>
          </article>
        </>
      )}
    </>
  );
}
