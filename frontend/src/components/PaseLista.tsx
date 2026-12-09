import { useEffect, useMemo, useState } from "react";
import { api, ApiError } from "../lib/api";
import { Boton, CajaError, Cargando, useAvisos } from "./ui";

interface Fila { id_inscripcion: number; matricula: string; nombre: string; presente: boolean | null; clases: number; asistencias: number }
interface Dia { fecha: string; presentes: number; faltas: number }
interface Respuesta { fecha: string; lista: Fila[]; dias: Dia[] }

/** Fecha de hoy en México como AAAA-MM-DD (para el campo de fecha). */
function hoyMexico() {
  const p = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Mexico_City", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
  return p; // en-CA ya da AAAA-MM-DD
}
const fechaCorta = (f: string) => new Date(`${f}T12:00:00`).toLocaleDateString("es-MX", { weekday: "short", day: "numeric", month: "short" });

/** Pase de lista por día: presente o falta. Al guardar, el % de asistencia se calcula solo. */
export function PaseLista({ idActividad, alGuardar }: { idActividad: number; alGuardar: () => void }) {
  const hoy = hoyMexico();
  const [fecha, setFecha] = useState(hoy);
  const [datos, setDatos] = useState<Respuesta | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [cargando, setCargando] = useState(false);
  const [marcas, setMarcas] = useState<Record<number, boolean>>({});
  const [guardando, setGuardando] = useState(false);
  const [n, setN] = useState(0);
  const avisar = useAvisos();

  useEffect(() => {
    if (!fecha) return;
    let vivo = true;
    setCargando(true);
    setError(null);
    api<Respuesta>(`/api/actividades/${idActividad}/asistencia?fecha=${fecha}`)
      .then((d) => {
        if (!vivo) return;
        setDatos(d);
        const m: Record<number, boolean> = {};
        d.lista.forEach((f) => { if (f.presente !== null) m[f.id_inscripcion] = f.presente; });
        setMarcas(m);
      })
      .catch((e) => vivo && setError((e as ApiError).message))
      .finally(() => vivo && setCargando(false));
    return () => { vivo = false; };
  }, [idActividad, fecha, n]);

  const lista = datos?.lista ?? [];
  const faltan = lista.filter((f) => marcas[f.id_inscripcion] === undefined).length;
  const yaPasada = useMemo(() => datos?.dias.some((d) => d.fecha === fecha) ?? false, [datos, fecha]);
  const presentes = lista.filter((f) => marcas[f.id_inscripcion]).length;

  async function guardar() {
    if (faltan) return avisar(`Marca a todos: faltan ${faltan} ${faltan === 1 ? "alumno" : "alumnos"}.`, "error");
    setGuardando(true);
    try {
      const r = await api<{ guardados: number; con_error: number; resultados: { mensaje: string | null }[] }>(
        `/api/actividades/${idActividad}/asistencia`,
        { method: "PUT", body: { fecha, lista: lista.map((f) => ({ id_inscripcion: f.id_inscripcion, presente: marcas[f.id_inscripcion] })) } },
      );
      if (r.con_error) avisar(`Se guardó la lista, pero ${r.con_error} no se pudo recalcular: ${r.resultados.find((x) => x.mensaje)?.mensaje ?? ""}`, "error");
      else avisar(`Lista del ${fechaCorta(fecha)} guardada: ${presentes} de ${lista.length} presentes. La asistencia se recalculó.`);
      setN((x) => x + 1);
      alGuardar();
    } catch (e) {
      avisar((e as ApiError).message, "error");
    } finally {
      setGuardando(false);
    }
  }

  return (
    <section className="bloque pase-lista">
      <div className="bloque-cabeza">
        <h2>Pasar lista</h2>
        <Boton onClick={guardar} cargando={guardando} disabled={!lista.length}>
          {yaPasada ? "Actualizar lista" : "Guardar lista"}
        </Boton>
      </div>
      <p className="texto-suave">
        Marca quién vino a la clase. Es la única forma de registrar la asistencia: al guardar, el porcentaje de cada alumno se calcula solo
        (clases a las que vino entre clases registradas) y su crédito se vuelve a evaluar.
      </p>
      <div className="pase-fecha">
        <label>
          <span>Día de la clase</span>
          <input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} />
        </label>
        {lista.length > 0 && (
          <div className="pase-rapido">
            <Boton variante="secundario" className="btn-chico" onClick={() => setMarcas(Object.fromEntries(lista.map((f) => [f.id_inscripcion, true])))}>Todos presentes</Boton>
            <span className="texto-suave">{yaPasada ? "Este día ya tiene lista; puedes corregirla." : `${presentes} presentes · faltan por marcar ${faltan}`}</span>
          </div>
        )}
      </div>
      {datos && datos.dias.length > 0 && (
        <div className="pase-dias" aria-label="Días con lista">
          {datos.dias.slice(0, 12).map((d) => (
            <button type="button" key={d.fecha} className={d.fecha === fecha ? "activo" : ""} onClick={() => setFecha(d.fecha)}>
              {fechaCorta(d.fecha)} <small>{d.presentes}/{d.presentes + d.faltas}</small>
            </button>
          ))}
        </div>
      )}
      {cargando && !datos && <Cargando texto="Cargando la lista…" />}
      {error && <CajaError mensaje={error} reintentar={() => setN((x) => x + 1)} />}
      {datos && lista.length === 0 && <p className="texto-suave">No hay alumnos activos en este grupo.</p>}
      {lista.length > 0 && (
        <ul className="pase-alumnos">
          {lista.map((f) => {
            const m = marcas[f.id_inscripcion];
            return (
              <li key={f.id_inscripcion}>
                <div>
                  <strong>{f.nombre}</strong>
                  <span className="texto-suave">{f.matricula} · vino a {f.asistencias} de {f.clases} {f.clases === 1 ? "clase" : "clases"}</span>
                </div>
                <div className="opciones-seg pase-opciones" role="group" aria-label={`Asistencia de ${f.nombre}`}>
                  <button type="button" className={m === true ? "activo" : ""} aria-pressed={m === true}
                    onClick={() => setMarcas((x) => ({ ...x, [f.id_inscripcion]: true }))}>Presente</button>
                  <button type="button" className={m === false ? "activo falta" : ""} aria-pressed={m === false}
                    onClick={() => setMarcas((x) => ({ ...x, [f.id_inscripcion]: false }))}>Falta</button>
                </div>
              </li>
            );
          })}
        </ul>
      )}
    </section>
  );
}
