import { useEffect, useMemo, useState } from "react";
import { TiraDias } from "../components/Horario";
import { Icono } from "../components/Icono";
import { Boton, CajaError, Campo, Cargando, DirigidaInsignia, Encabezado, EstadoCredito, Importante, Insignia, Modal, useAvisos, Vacio } from "../components/ui";
import { api, ApiError } from "../lib/api";
import { fechaHora } from "../lib/formato";
import { Enlace } from "../lib/router";
import { useSesion } from "../lib/sesion";
import { useCarga } from "../lib/useCarga";
import { SeccionMateriales } from "./Materiales";
import { PaseLista } from "../components/PaseLista";

interface Alumno {
  id_inscripcion: number;
  matricula: string;
  nombre: string;
  estado_inscripcion: string;
  porcentaje_asistencia: number | null;
  evidencia_cumplida: boolean | null;
  estatus_credito: string | null;
  fecha_evaluacion: string | null;
  clases: number;
  asistencias: number;
}
interface Respuesta {
  actividad: {
    nombre: string; descripcion: string | null; dias: string; hora_inicio: string; hora_fin: string;
    cupo_maximo: number; estado: string; aula: string; periodo: string; responsable: string | null;
    asistencia_minima: string | null; dirigida_a?: string;
  };
  lista: Alumno[];
}

/** Quita acentos y mayúsculas para que "angel" encuentre a "Ángel". */
const normal = (t: string) => t.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();

/** Arma la lista del grupo como archivo CSV (se abre en Excel) con lo que ya está guardado (SCRUM-68). */
function descargarLista(datos: Respuesta) {
  const celda = (v: string | number | null | undefined) => {
    const t = v == null ? "" : String(v);
    return /[",\n;]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
  };
  const filas = [
    ["Matrícula", "Nombre", "Inscripción", "Clases", "Asistencias", "Asistencia (%)", "Evidencia", "Crédito"],
    ...datos.lista.map((a) => [
      a.matricula, a.nombre, a.estado_inscripcion, a.clases, a.asistencias,
      a.porcentaje_asistencia === null ? "" : Number(a.porcentaje_asistencia),
      a.evidencia_cumplida ? "Entregada" : "No entregada",
      a.estado_inscripcion === "Cancelada" ? "Dado de baja" : a.estatus_credito ?? "Pendiente",
    ]),
  ];
  const texto = "\ufeff" + filas.map((f) => f.map(celda).join(",")).join("\r\n");
  const d = new Date();
  const hoy = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  const nombre = `lista-${normal(datos.actividad.nombre).replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "")}-${hoy}.csv`;
  const url = URL.createObjectURL(new Blob([texto], { type: "text/csv;charset=utf-8" }));
  const enlace = document.createElement("a");
  enlace.href = url;
  enlace.download = nombre;
  document.body.appendChild(enlace);
  enlace.click();
  enlace.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export function Grupo({ params }: { params: Record<string, string> }) {
  const id = Number(params.id);
  const { usuario } = useSesion();
  const { datos, error, cargando, recargar } = useCarga<Respuesta>(`/api/actividades/${id}/grupo`);
  const [evidencia, setEvidencia] = useState<Record<number, boolean>>({});
  const [errores, setErrores] = useState<Record<number, string>>({});
  const [guardando, setGuardando] = useState(false);
  const [buscar, setBuscar] = useState("");
  const [baja, setBaja] = useState<Alumno | null>(null);
  const [motivo, setMotivo] = useState("");
  const [dandoBaja, setDandoBaja] = useState(false);
  const avisar = useAvisos();
  const esAdmin = usuario?.rol === "Administrador";

  useEffect(() => {
    if (!datos) return;
    const inicial: Record<number, boolean> = {};
    datos.lista.forEach((a) => { inicial[a.id_inscripcion] = !!a.evidencia_cumplida; });
    setEvidencia(inicial);
    setErrores({});
  }, [datos]);

  const visibles = useMemo(() => {
    const q = normal(buscar.trim());
    return (datos?.lista ?? []).filter((a) => !q || normal(`${a.nombre} ${a.matricula}`).includes(q));
  }, [datos, buscar]);
  const activos = useMemo(() => (datos?.lista ?? []).filter((a) => a.estado_inscripcion === "Activa"), [datos]);
  const abierta = datos?.actividad.estado === "Activa" || datos?.actividad.estado === "Llena";
  const cambios = activos.filter((a) => evidencia[a.id_inscripcion] !== undefined && evidencia[a.id_inscripcion] !== !!a.evidencia_cumplida);

  async function guardar() {
    setGuardando(true);
    try {
      const r = await api<{ guardados: number; con_error: number; resultados: { id_inscripcion: number; guardado: boolean; mensaje: string | null }[] }>(
        `/api/actividades/${id}/evidencias`,
        {
          method: "PUT",
          body: { capturas: cambios.map((a) => ({ id_inscripcion: a.id_inscripcion, evidencia_cumplida: evidencia[a.id_inscripcion] })) },
        },
      );
      const fallos: Record<number, string> = {};
      r.resultados.filter((x) => !x.guardado).forEach((x) => (fallos[x.id_inscripcion] = x.mensaje ?? "No se guardó"));
      if (r.con_error) avisar(`Se guardaron ${r.guardados}; ${r.con_error} no se pudieron guardar.`, "error");
      else avisar(`Evidencia guardada (${r.guardados} ${r.guardados === 1 ? "alumno" : "alumnos"}). El crédito se recalculó.`);
      recargar();
      setTimeout(() => setErrores(fallos), 0);
    } catch (e) {
      avisar((e as ApiError).message, "error");
    } finally {
      setGuardando(false);
    }
  }

  async function darDeBaja() {
    if (!baja) return;
    if (motivo.trim().length < 5) return avisar("Escribe el motivo de la baja (mínimo 5 caracteres).", "error");
    setDandoBaja(true);
    try {
      await api(`/api/inscripciones/${baja.id_inscripcion}/baja`, { method: "POST", body: { motivo: motivo.trim() } });
      avisar(`${baja.nombre} quedó dado de baja y se le avisó por correo.`);
      setBaja(null);
      setMotivo("");
      recargar();
    } catch (e) {
      avisar((e as ApiError).message, "error");
    } finally {
      setDandoBaja(false);
    }
  }

  const volver = usuario?.rol === "Administrador" || usuario?.rol === "Personal" ? "/actividades" : "/grupos";

  return (
    <>
      <Enlace a={volver} className="regresar">← {volver === "/grupos" ? "Mis grupos" : "Actividades"}</Enlace>
      {cargando && !datos && <Cargando />}
      {error && <CajaError mensaje={error} reintentar={recargar} />}
      {datos && (
        <>
          <Encabezado titulo={datos.actividad.nombre} texto={`${datos.actividad.periodo} · ${datos.actividad.aula}${datos.actividad.responsable ? ` · ${datos.actividad.responsable}` : ""}`}
            acciones={<><DirigidaInsignia valor={datos.actividad.dirigida_a} /><Insignia valor={datos.actividad.estado} /></>} />
          <div className="ficha">
            <TiraDias dias={datos.actividad.dias} inicio={datos.actividad.hora_inicio} fin={datos.actividad.hora_fin} />
          </div>
          <Importante titulo="Cómo se acredita">
            Necesita <strong>{datos.actividad.asistencia_minima ?? "80"}% de asistencia</strong> y la <strong>evidencia entregada</strong>.
            La asistencia se calcula sola con el <strong>pase de lista</strong>; tú solo marcas la evidencia. El sistema decide si queda
            <strong> Acreditado</strong> o <strong>No acreditado</strong>, y queda definitivo al cerrar la actividad.
          </Importante>

          {abierta && activos.length > 0 && <PaseLista idActividad={id} alGuardar={recargar} />}

          <section className="bloque">
            <div className="bloque-cabeza">
              <h2>Lista del grupo <span className="contador">{datos.lista.length}</span></h2>
              {abierta && (
                <Boton onClick={guardar} cargando={guardando} disabled={cambios.length === 0}>
                  {cambios.length ? `Guardar evidencia (${cambios.length})` : "Sin cambios"}
                </Boton>
              )}
            </div>
            {datos.lista.length > 0 && (
              <div className="filtros">
                <label className="buscador">
                  <Icono nombre="buscar" tam={18} />
                  <input type="search" placeholder="Nombre o matrícula" value={buscar}
                    onChange={(e) => setBuscar(e.target.value)} aria-label="Buscar alumno en el grupo" />
                </label>
                <Boton variante="secundario" icono="descargar" onClick={() => descargarLista(datos)}
                  title="Descarga la lista con lo que ya está guardado; se abre en Excel">Descargar lista</Boton>
                {abierta && activos.length > 0 && (
                  <Boton variante="secundario" className="btn-chico"
                    onClick={() => setEvidencia((x) => ({ ...x, ...Object.fromEntries(activos.map((a) => [a.id_inscripcion, true])) }))}>
                    Todos entregaron evidencia
                  </Boton>
                )}
              </div>
            )}
            {datos.lista.length === 0 ? (
              <Vacio titulo="Nadie se ha inscrito todavía" texto="Cuando los alumnos se inscriban, aparecerán aquí." />
            ) : visibles.length === 0 ? (
              <Vacio titulo="Ningún alumno coincide" texto="Revisa el nombre o la matrícula que escribiste." />
            ) : (
              <div className="tabla-envoltura">
                <table className="tabla tabla-captura">
                  <thead>
                    <tr>
                      <th scope="col">Alumno</th>
                      <th scope="col">Asistencia</th>
                      <th scope="col">Evidencia</th>
                      <th scope="col">Crédito</th>
                      {esAdmin && abierta && <th scope="col"><span className="sr">Acciones</span></th>}
                    </tr>
                  </thead>
                  <tbody>
                    {visibles.map((a) => {
                      const editable = abierta && a.estado_inscripcion === "Activa";
                      const marcada = evidencia[a.id_inscripcion] ?? !!a.evidencia_cumplida;
                      return (
                        <tr key={a.id_inscripcion}>
                          <td data-col="Alumno">
                            <strong>{a.nombre}</strong>
                            <span className="texto-suave">{a.matricula}</span>
                          </td>
                          <td data-col="Asistencia">
                            {a.porcentaje_asistencia === null ? <em className="texto-suave">Sin lista</em> : <strong>{Number(a.porcentaje_asistencia).toFixed(0)}%</strong>}
                            <span className="texto-suave mini">
                              {a.clases > 0 ? `Vino a ${a.asistencias} de ${a.clases} ${a.clases === 1 ? "clase" : "clases"}` : "Aún no se pasa lista"}
                            </span>
                          </td>
                          <td data-col="Evidencia">
                            <label className="interruptor">
                              <input type="checkbox" disabled={!editable} checked={marcada}
                                onChange={(e) => setEvidencia((x) => ({ ...x, [a.id_inscripcion]: e.target.checked }))} />
                              <span>{marcada ? "Entregada" : "No entregada"}</span>
                            </label>
                            {errores[a.id_inscripcion] && <span className="campo-msg">{errores[a.id_inscripcion]}</span>}
                          </td>
                          <td data-col="Crédito">
                            <EstadoCredito chico valor={a.estatus_credito}
                              detalle={a.estado_inscripcion === "Activa" && a.estatus_credito !== "Pendiente" ? "Preliminar hasta el cierre" : undefined} />
                            {a.fecha_evaluacion && <span className="texto-suave mini">{fechaHora(a.fecha_evaluacion)}</span>}
                            {cambios.some((x) => x.id_inscripcion === a.id_inscripcion) && (
                              <span className="sin-guardar">Sin guardar: el crédito se actualiza al dar clic en Guardar.</span>
                            )}
                          </td>
                          {esAdmin && abierta && (
                            <td data-col="Acciones">
                              {a.estado_inscripcion === "Activa" && (
                                <button className="icono-btn con-texto cuidado" onClick={() => { setBaja(a); setMotivo(""); }}
                                  aria-label={`Dar de baja a ${a.nombre}`} title="Dar de baja (caso especial)">
                                  <Icono nombre="cerrar" tam={18} /><span>Dar de baja</span>
                                </button>
                              )}
                            </td>
                          )}
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <SeccionMateriales idActividad={id} compacta />

          <Modal titulo="Dar de baja (caso especial)" abierto={!!baja} alCerrar={() => setBaja(null)}
            pie={<>
              <Boton variante="fantasma" onClick={() => setBaja(null)} disabled={dandoBaja}>Cancelar</Boton>
              <Boton variante="peligro" onClick={darDeBaja} cargando={dandoBaja}>Sí, dar de baja</Boton>
            </>}>
            {baja && (
              <>
                <p>Vas a cancelar la inscripción de <strong>{baja.nombre}</strong> ({baja.matricula}) en <strong>{datos.actividad.nombre}</strong>.
                  Se liberará su lugar y se le avisará por correo con el motivo.</p>
                <Campo etiqueta="Motivo de la baja" ayuda="Obligatorio. Queda guardado en la Bitácora.">
                  <textarea value={motivo} maxLength={300} rows={3} onChange={(e) => setMotivo(e.target.value)}
                    placeholder="Ej. Cambio de horario de trabajo comprobado" />
                </Campo>
              </>
            )}
          </Modal>
        </>
      )}
    </>
  );
}
