import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from "react";
import { api, cuandoExpire, guardarSesion, leerSesion, type Sesion } from "./api";
import type { Usuario } from "./tipos";

interface Ctx {
  usuario: Usuario | null;
  cargando: boolean;
  aviso: string | null;
  entrar: (correo: string, contrasena: string) => Promise<void>;
  salir: () => Promise<void>;
  recargarUsuario: () => Promise<void>;
}

const SesionCtx = createContext<Ctx>(null as unknown as Ctx);

/** Tiempo sin usar la app después del cual se cierra la sesión (RNF-006). */
export const LIMITE_INACTIVIDAD_MS = 30 * 60 * 1000; // 30 minutos
const CLAVE_ACTIVIDAD = "sigae.ultimaActividad";
const EVENTOS_ACTIVIDAD = ["pointerdown", "keydown", "scroll", "touchstart", "mousemove"] as const;

function leerUltimaActividad(): number {
  try {
    return Number(localStorage.getItem(CLAVE_ACTIVIDAD)) || 0;
  } catch {
    return 0;
  }
}

function marcarActividad() {
  try {
    localStorage.setItem(CLAVE_ACTIVIDAD, String(Date.now()));
  } catch {
    /* sin almacenamiento: solo se pierde el aviso entre pestañas */
  }
}

export function ProveedorSesion({ children }: { children: ReactNode }) {
  const [usuario, setUsuario] = useState<Usuario | null>(null);
  const [cargando, setCargando] = useState(true);
  const [aviso, setAviso] = useState<string | null>(null);

  useEffect(() => {
    cuandoExpire(() => {
      setUsuario(null);
      setAviso("Tu sesión expiró. Vuelve a iniciar sesión.");
    });
    if (!leerSesion()) {
      setCargando(false);
      return;
    }
    api<Usuario>("/api/auth/me")
      .then(setUsuario)
      .catch(() => guardarSesion(null))
      .finally(() => setCargando(false));
  }, []);

  const entrar = useCallback(async (correo: string, contrasena: string) => {
    const r = await api<{ sesion: Sesion; usuario: Usuario }>("/api/auth/login", {
      method: "POST",
      body: { correo, contrasena },
      sinSesion: true,
    });
    guardarSesion(r.sesion);
    marcarActividad();
    setAviso(null);
    setUsuario(r.usuario);
  }, []);

  const salir = useCallback(async () => {
    try {
      await api("/api/auth/logout", { method: "POST" });
    } catch {
      /* aunque falle, se borra la sesión local */
    }
    guardarSesion(null);
    try {
      localStorage.removeItem(CLAVE_ACTIVIDAD);
    } catch {
      /* nada que borrar */
    }
    setUsuario(null);
  }, []);

  // Cierre de sesión por inactividad. La última actividad se guarda en el
  // navegador para que todas las pestañas abiertas de SIGAE la compartan.
  useEffect(() => {
    if (!usuario) return;
    if (!leerUltimaActividad()) marcarActividad();
    let ultimaEscritura = 0;
    const alUsar = () => {
      const ahora = Date.now();
      if (ahora - ultimaEscritura > 15_000) {
        ultimaEscritura = ahora;
        marcarActividad();
      }
    };
    const revisar = () => {
      if (Date.now() - leerUltimaActividad() >= LIMITE_INACTIVIDAD_MS) {
        setAviso("Tu sesión se cerró por inactividad. Vuelve a iniciar sesión.");
        void salir();
      }
    };
    EVENTOS_ACTIVIDAD.forEach((e) => window.addEventListener(e, alUsar, { passive: true }));
    document.addEventListener("visibilitychange", revisar);
    revisar();
    const reloj = window.setInterval(revisar, 30_000);
    return () => {
      EVENTOS_ACTIVIDAD.forEach((e) => window.removeEventListener(e, alUsar));
      document.removeEventListener("visibilitychange", revisar);
      window.clearInterval(reloj);
    };
  }, [usuario, salir]);

  const recargarUsuario = useCallback(async () => {
    setUsuario(await api<Usuario>("/api/auth/me"));
  }, []);

  return <SesionCtx.Provider value={{ usuario, cargando, aviso, entrar, salir, recargarUsuario }}>{children}</SesionCtx.Provider>;
}

export const useSesion = () => useContext(SesionCtx);
