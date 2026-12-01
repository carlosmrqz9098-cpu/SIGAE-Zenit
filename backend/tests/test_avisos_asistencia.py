"""Pruebas de los avisos por correo y del pase de lista por día (sin red ni base de datos).

- El correo se manda solo si hay usuario y contraseña de SMTP; si Gmail falla,
  la operación del usuario no se cae.
- Al guardar métricas o pasar lista, se avisa solo a los alumnos cuyo crédito CAMBIÓ.
- El pase de lista rechaza listas vacías y fechas mal escritas.
"""
from contextlib import contextmanager
from types import SimpleNamespace

import pytest
from pydantic import ValidationError

from app.core import correo
from app.routers import grupos
from app.schemas import PaseDeLista


def _ajustes(usuario="", contrasena=""):
    return SimpleNamespace(smtp_host="smtp.gmail.com", smtp_puerto=465, smtp_usuario=usuario,
                           smtp_contrasena=contrasena, smtp_remitente="", url_app="https://sigae-itp.vercel.app")


# ------------------------------------------------------------------ correo
def test_sin_smtp_configurado_no_se_manda(monkeypatch):
    monkeypatch.setattr(correo, "get_settings", lambda: _ajustes())
    assert correo.enviar("alumno@pachuca.tecnm.mx", "Prueba", "Hola") is False


def test_con_smtp_se_manda_por_ssl(monkeypatch):
    enviados = []

    class SMTPFalso:
        def __init__(self, host, puerto, context=None, timeout=None):
            assert (host, puerto) == ("smtp.gmail.com", 465)
        def __enter__(self):
            return self
        def __exit__(self, *a):
            return False
        def login(self, u, c):
            assert u == "sigae@gmail.com"
        def send_message(self, msg):
            enviados.append(msg)

    monkeypatch.setattr(correo, "get_settings", lambda: _ajustes("sigae@gmail.com", "clave-de-app"))
    monkeypatch.setattr(correo.smtplib, "SMTP_SSL", SMTPFalso)
    assert correo.enviar("alumno@pachuca.tecnm.mx", "Te inscribiste a Robótica", "Hola") is True
    assert enviados[0]["To"] == "alumno@pachuca.tecnm.mx"
    assert enviados[0]["Subject"] == "SIGAE · Te inscribiste a Robótica"


def test_si_gmail_falla_no_se_cae(monkeypatch):
    def explota(*a, **k):
        raise OSError("sin conexión")

    monkeypatch.setattr(correo, "get_settings", lambda: _ajustes("sigae@gmail.com", "clave-de-app"))
    monkeypatch.setattr(correo.smtplib, "SMTP_SSL", explota)
    assert correo.enviar("alumno@pachuca.tecnm.mx", "Prueba", "Hola") is False


# ------------------------------------------------------------------ avisos de crédito
class TareasFalsas:
    def __init__(self):
        self.lista = []

    def add_task(self, fn, *args):
        self.lista.append((fn.__name__, args))


def test_solo_se_avisa_a_quien_le_cambio_el_credito(monkeypatch):
    pedidos = []

    class ConnFalsa:
        def execute(self, sql, params):
            pedidos.append(params[0])
            return SimpleNamespace(fetchall=lambda: [
                {"correo": "a2@pachuca.tecnm.mx", "nombre": "Ana", "actividad": "Danza", "estatus": "Acreditado", "asistencia": 90},
            ])

    @contextmanager
    def sistema():
        yield ConnFalsa()

    monkeypatch.setattr(grupos, "conexion_sistema", sistema)
    tareas = TareasFalsas()
    antes = {1: "Pendiente", 2: "Pendiente", 3: "Acreditado"}
    resultados = [
        {"id_inscripcion": 1, "guardado": True, "estatus_credito": "Pendiente"},    # no cambió
        {"id_inscripcion": 2, "guardado": True, "estatus_credito": "Acreditado"},   # cambió → aviso
        {"id_inscripcion": 3, "guardado": True, "estatus_credito": "Acreditado"},   # ya estaba
        {"id_inscripcion": 4, "guardado": False, "estatus_credito": None},          # no se guardó
    ]
    grupos._avisar_creditos(tareas, antes, resultados)
    assert pedidos == [[2]]
    assert tareas.lista == [("aviso_credito", ("a2@pachuca.tecnm.mx", "Ana", "Danza", "Acreditado", 90))]


def test_sin_cambios_no_consulta_ni_avisa(monkeypatch):
    def no_debe_llamarse():
        raise AssertionError("no debía consultar la base")

    monkeypatch.setattr(grupos, "conexion_sistema", no_debe_llamarse)
    tareas = TareasFalsas()
    grupos._avisar_creditos(tareas, {1: "Pendiente"}, [{"id_inscripcion": 1, "guardado": True, "estatus_credito": "Pendiente"}])
    assert tareas.lista == []


# ------------------------------------------------------------------ pase de lista
def test_pase_de_lista_correcto():
    p = PaseDeLista(fecha="2026-11-30", lista=[{"id_inscripcion": 7, "presente": True}])
    assert str(p.fecha) == "2026-11-30" and p.lista[0].presente is True


@pytest.mark.parametrize("datos", [
    {"fecha": "2026-11-30", "lista": []},
    {"fecha": "30/11/2026", "lista": [{"id_inscripcion": 7, "presente": True}]},
    {"fecha": "2026-11-30", "lista": [{"id_inscripcion": 7}]},
])
def test_pase_de_lista_invalido(datos):
    with pytest.raises(ValidationError):
        PaseDeLista(**datos)
