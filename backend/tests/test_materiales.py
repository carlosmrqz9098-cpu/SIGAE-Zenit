"""Pruebas de la confirmación de subida de materiales (no necesitan base de datos).

Antes, si alguien sin permiso confirmaba la ruta de un material ajeno, la base
rechazaba el registro y el backend, al "limpiar", borraba ese archivo de Storage.
Estas pruebas revisan que eso ya no pase y que la limpieza siga funcionando
cuando el archivo sí es nuevo.
"""
from contextlib import contextmanager

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.core.errores import registrar_manejadores
from app.core.seguridad import UsuarioActual, get_usuario_actual
from app.routers import materiales

RUTA = "actividad_7/" + "a" * 32 + "_guia.pdf"


class _Resultado:
    def __init__(self, fila):
        self._fila = fila

    def fetchone(self):
        return self._fila


class _ConexionFalsa:
    def __init__(self, puede: bool, ya_registrado: bool, falla_registro: bool):
        self.puede, self.ya_registrado, self.falla_registro = puede, ya_registrado, falla_registro

    def execute(self, sql: str, params=None):
        if "puede_gestionar_actividad" in sql:
            return _Resultado({"ok": self.puede})
        if "from sigae.material where ruta_archivo" in sql:
            return _Resultado({"?column?": 1} if self.ya_registrado else None)
        if "tamano_maximo_mb" in sql:
            return _Resultado({"valor": "5"})
        if "registrar_material" in sql:
            if self.falla_registro:
                raise RuntimeError("fallo al registrar")
            return _Resultado({"id": 99})
        raise AssertionError(f"Consulta no esperada: {sql}")


@pytest.fixture
def entorno(monkeypatch):
    borrados: list[str] = []
    estado = {"puede": True, "ya_registrado": False, "falla_registro": False}

    @contextmanager
    def conexion_falsa(_id_auth):
        yield _ConexionFalsa(**estado)

    monkeypatch.setattr(materiales, "conexion_usuario", conexion_falsa)
    monkeypatch.setattr(materiales.supabase, "info_archivo", lambda ruta: {"metadata": {"size": 1000}})
    monkeypatch.setattr(materiales.supabase, "borrar_archivo", borrados.append)

    app = FastAPI()
    registrar_manejadores(app)
    app.include_router(materiales.router)
    app.dependency_overrides[get_usuario_actual] = lambda: UsuarioActual(
        id_auth="u", id_usuario=1, nombre="Prueba", correo="p@sigae.test", rol="Alumno",
        matricula="21200123", activo=True, es_responsable=False)
    cliente = TestClient(app, raise_server_exceptions=False)
    return cliente, estado, borrados


def _confirmar(cliente, ruta=RUTA):
    return cliente.post("/api/actividades/7/materiales",
                        json={"ruta": ruta, "nombre": "guia.pdf", "tipo_mime": "application/pdf"})


def test_sin_permiso_no_borra_el_archivo(entorno):
    cliente, estado, borrados = entorno
    estado["puede"] = False
    r = _confirmar(cliente)
    assert r.status_code == 403
    assert borrados == []


def test_ruta_de_material_ya_registrado_no_se_borra(entorno):
    cliente, estado, borrados = entorno
    estado["ya_registrado"] = True
    r = _confirmar(cliente)
    assert r.status_code == 409
    assert borrados == []


@pytest.mark.parametrize("ruta", [
    "actividad_8/" + "a" * 32 + "_guia.pdf",      # otra actividad
    "actividad_7/../actividad_8/x.pdf",           # intento de salir de la carpeta
    "actividad_7/guia.pdf",                       # sin el identificador que genera el backend
])
def test_rutas_invalidas(entorno, ruta):
    cliente, _, borrados = entorno
    assert _confirmar(cliente, ruta).status_code == 422
    assert borrados == []


def test_registro_correcto(entorno):
    cliente, _, borrados = entorno
    r = _confirmar(cliente)
    assert r.status_code == 201
    assert r.json() == {"id_material": 99}
    assert borrados == []


def test_si_falla_el_registro_se_limpia_el_archivo_nuevo(entorno):
    cliente, estado, borrados = entorno
    estado["falla_registro"] = True
    assert _confirmar(cliente).status_code == 500
    assert borrados == [RUTA]
