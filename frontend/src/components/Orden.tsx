import { useMemo, useState, type ReactNode } from "react";

// ------------------------------------------------------------------ Ordenar tablas
// Clic en el título de una columna: primero A→Z (↑), otro clic Z→A (↓).
// Ordena la lista que ya viene filtrada, así que respeta el buscador y los filtros.

export type Direccion = "asc" | "desc";
export interface Orden<C extends string> { columna: C; direccion: Direccion }

// Compara números como números y textos sin importar mayúsculas ni acentos ("Ángel" junto a "Ana").
function comparar(a: unknown, b: unknown) {
  if (typeof a === "number" && typeof b === "number") return a - b;
  return String(a).localeCompare(String(b), "es", { sensitivity: "base", numeric: true });
}

export function useOrden<T, C extends string>(lista: T[], valor: (fila: T, columna: C) => string | number | null | undefined) {
  const [orden, setOrden] = useState<Orden<C> | null>(null);

  const ordenada = useMemo(() => {
    if (!orden) return lista;
    const signo = orden.direccion === "asc" ? 1 : -1;
    return [...lista].sort((x, y) => {
      const a = valor(x, orden.columna);
      const b = valor(y, orden.columna);
      // Los vacíos siempre al final, sin importar la dirección
      if (a == null || a === "") return b == null || b === "" ? 0 : 1;
      if (b == null || b === "") return -1;
      return signo * comparar(a, b);
    });
  }, [lista, orden, valor]);

  const alternar = (columna: C) =>
    setOrden((o) => (o?.columna === columna && o.direccion === "asc" ? { columna, direccion: "desc" } : { columna, direccion: "asc" }));

  return { ordenada, orden, alternar, setOrden };
}

export function ThOrdenable<C extends string>({ columna, orden, alternar, children }: {
  columna: C; orden: Orden<C> | null; alternar: (c: C) => void; children: ReactNode;
}) {
  const activa = orden?.columna === columna;
  const direccion = activa ? orden.direccion : null;
  return (
    <th scope="col" aria-sort={direccion === "asc" ? "ascending" : direccion === "desc" ? "descending" : "none"}>
      <button type="button" className="th-orden" onClick={() => alternar(columna)}>
        <span>{children}</span>
        <span className="th-flecha" aria-hidden>{direccion === "asc" ? "↑" : direccion === "desc" ? "↓" : "↕"}</span>
      </button>
    </th>
  );
}

/** En el celular los títulos de la tabla se ocultan, así que ahí se ordena con esta lista. */
export function OrdenMovil<C extends string>({ opciones, orden, setOrden }: {
  opciones: { columna: C; texto: string }[]; orden: Orden<C> | null; setOrden: (o: Orden<C> | null) => void;
}) {
  const valor = orden ? `${orden.columna}:${orden.direccion}` : "";
  return (
    <label className="orden-movil">
      <span>Ordenar por</span>
      <select value={valor} onChange={(e) => {
        const [columna, direccion] = e.target.value.split(":") as [C, Direccion];
        setOrden(e.target.value ? { columna, direccion } : null);
      }}>
        <option value="">Como vienen</option>
        {opciones.flatMap((o) => [
          <option key={`${o.columna}a`} value={`${o.columna}:asc`}>{o.texto} (A→Z, menor a mayor)</option>,
          <option key={`${o.columna}d`} value={`${o.columna}:desc`}>{o.texto} (Z→A, mayor a menor)</option>,
        ])}
      </select>
    </label>
  );
}
