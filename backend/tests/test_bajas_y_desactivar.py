"""Bajas solo por el Administrador, desactivar actividades (INC-10) y evidencia (sin base de datos).

Se reemplaza la conexión a la base por una falsa que responde lo mismo que las
funciones de la migración 21, y se revisan permisos, respuestas y correos.
"""
from contextlib import contextmanager

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.core.errores import registrar_manejadores
from app.core.seguridad import UsuarioActual, get_usuario_actual
from app.routers import administracion, alumno, grupos


def _usuario(rol: str) -> UsuarioActual:
    return UsuarioActual(id_auth="u", id_usuario=1, nombre="Prueba", correo="p@sigae.test", rol=rol,
                         matricula=None, activo=True, es_responsable=False)


class _Resultado:
    def __init__(self, filas):
        self._filas = filas

    def fetchone(self):
        return self._filas[0] if self._filas else None

    def fetchall(self):
        return self._filas


@pytest.fixture
def entorno(monkeypatch):
    consultas: list[tuple[str, tuple]] = []
    avisos: list[tuple] = []

    class Conexion:
        def execute(self, sql, params=()):
            consultas.append((sql, params))
            if "sigae.dar_de_baja" in sql:
                return _Resultado([{"id_inscripcion": params[0], "correo": "ana@pachuca.tecnm.mx", "alumno": "Ana",
                                    "actividad": "Danza", "lugares_disponibles": 3}])
            if "sigae.desactivar_actividad" in sql:
                return _Resultado([{"r": {"id_actividad": params[0], "estado": "Inactiva", "actividad": "Danza",
                                          "cancelados": [{"correo": "ana@pachuca.tecnm.mx", "nombre": "Ana"},
                                                         {"correo": "beto@pachuca.tecnm.mx", "nombre": "Beto"}]}}])
            if "guardar_evidencias_lote" in sql:
                return _Resultado([{"id_inscripcion": 5, "guardado": True, "estatus_credito": "Pendiente"}])
            return _Resultado([])

    @contextmanager
    def conexion(*_):
        yield Conexion()

    for modulo in (administracion, grupos):
        monkeypatch.setattr(modulo, "conexion_usuario", conexion)
    monkeypatch.setattr(grupos, "conexion_sistema", conexion)
    monkeypatch.setattr(administracion.correo, "aviso_baja", lambda *a: avisos.append(("baja", *a)))
    monkeypatch.setattr(administracion.correo, "aviso_actividad_cancelada", lambda *a: avisos.append(("cancelada", *a)))

    app = FastAPI()
    registrar_manejadores(app)
    for r in (administracion, alumno, grupos):
        app.include_router(r.router)
    rol = {"valor": "Administrador"}
    app.dependency_overrides[get_usuario_actual] = lambda: _usuario(rol["valor"])
    return TestClient(app, raise_server_exceptions=False), rol, consultas, avisos


# ------------------------------------------------------------------ bajas
def test_el_alumno_ya_no_tiene_ruta_para_darse_de_baja(entorno):
    cliente, rol, *_ = entorno
    rol["valor"] = "Alumno"
    assert cliente.delete("/api/inscripciones/7").status_code in (404, 405)


@pytest.mark.parametrize("quien", ["Alumno", "Docente", "Personal"])
def test_solo_el_administrador_da_de_baja(entorno, quien):
    cliente, rol, consultas, avisos = entorno
    rol["valor"] = quien
    r = cliente.post("/api/inscripciones/7/baja", json={"motivo": "Cambio de turno en su trabajo"})
    assert r.status_code == 403
    assert consultas == [] and avisos == []


def test_baja_pide_motivo(entorno):
    cliente, _, consultas, _ = entorno
    assert cliente.post("/api/inscripciones/7/baja", json={"motivo": ""}).status_code == 422
    assert cliente.post("/api/inscripciones/7/baja", json={}).status_code == 422
    assert consultas == []


def test_baja_del_administrador_avisa_con_el_motivo(entorno):
    cliente, _, consultas, avisos = entorno
    r = cliente.post("/api/inscripciones/7/baja", json={"motivo": "Cambio de turno en su trabajo"})
    assert r.status_code == 200
    assert r.json() == {"id_inscripcion": 7, "lugares_disponibles": 3}
    assert consultas[0][1] == (7, "Cambio de turno en su trabajo")
    assert avisos == [("baja", "ana@pachuca.tecnm.mx", "Ana", "Danza", "Cambio de turno en su trabajo")]


# ------------------------------------------------------------------ desactivar (INC-10)
def test_desactivar_avisa_a_cada_alumno_cancelado(entorno):
    cliente, _, _, avisos = entorno
    r = cliente.post("/api/actividades/3/desactivar")
    assert r.status_code == 200
    assert r.json() == {"id_actividad": 3, "estado": "Inactiva", "inscripciones_canceladas": 2}
    assert avisos == [("cancelada", "ana@pachuca.tecnm.mx", "Ana", "Danza"),
                      ("cancelada", "beto@pachuca.tecnm.mx", "Beto", "Danza")]


def test_docente_y_alumno_no_desactivan(entorno):
    cliente, rol, consultas, _ = entorno
    for quien in ("Docente", "Alumno"):
        rol["valor"] = quien
        assert cliente.post("/api/actividades/3/desactivar").status_code == 403
    assert consultas == []


# ------------------------------------------------------------------ evidencia
def test_la_ruta_de_porcentajes_a_mano_ya_no_existe(entorno):
    cliente, *_ = entorno
    r = cliente.put("/api/actividades/3/metricas",
                    json={"capturas": [{"id_inscripcion": 5, "porcentaje_asistencia": 100, "evidencia_cumplida": True}]})
    assert r.status_code in (404, 405)


def test_evidencia_se_manda_sin_porcentaje(entorno):
    cliente, rol, consultas, _ = entorno
    rol["valor"] = "Docente"
    r = cliente.put("/api/actividades/3/evidencias",
                    json={"capturas": [{"id_inscripcion": 5, "evidencia_cumplida": True, "porcentaje_asistencia": 100}]})
    assert r.status_code == 200
    assert r.json()["guardados"] == 1
    sql, params = next(c for c in consultas if "guardar_evidencias_lote" in c[0])
    assert params == (3, '[{"id_inscripcion": 5, "evidencia_cumplida": true}]')
