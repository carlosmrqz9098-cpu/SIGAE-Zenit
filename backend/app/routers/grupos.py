"""Grupos: lista de participantes y captura de asistencia y evidencia.

El docente (o el responsable de la actividad) solo captura métricas. El estatus
del crédito (Acreditado / No acreditado / Pendiente) lo calcula la base de
datos; nadie lo puede escribir a mano.
"""
import json
from datetime import date

from fastapi import APIRouter, BackgroundTasks, Depends

from app.core import correo
from app.core.database import conexion_sistema, conexion_usuario
from app.core.errores import ErrorSIGAE
from app.core.seguridad import UsuarioActual, get_usuario_actual
from app.schemas import CapturaLote, PaseDeLista

router = APIRouter(prefix="/api", tags=["Grupos"])


@router.get("/grupos", summary="Actividades de las que soy responsable")
def mis_grupos(usuario: UsuarioActual = Depends(get_usuario_actual)):
    with conexion_usuario(usuario.id_auth) as conn:
        return conn.execute("select * from sigae.mis_grupos()").fetchall()


@router.get("/actividades/{id_actividad}/grupo", summary="Datos de la actividad y lista del grupo")
def grupo(id_actividad: int, usuario: UsuarioActual = Depends(get_usuario_actual)):
    with conexion_usuario(usuario.id_auth) as conn:
        if not conn.execute("select sigae.puede_gestionar_actividad(%s) as ok", (id_actividad,)).fetchone()["ok"]:
            raise ErrorSIGAE(403, "No eres responsable de esta actividad", "SGA03")
        actividad = conn.execute(
            """
            select a.id_actividad, a.nombre, a.descripcion, a.dias, a.hora_inicio, a.hora_fin,
                   a.cupo_maximo, a.dirigida_a, a.estado::text as estado, au.nombre as aula, p.nombre as periodo,
                   p.estado::text as estado_periodo, r.nombre as responsable,
                   (select ps.valor from sigae.parametro_sistema ps
                     where ps.clave = 'asistencia_minima') as asistencia_minima
              from sigae.actividad a
              join sigae.aula au on au.id_aula = a.id_aula
              join sigae.periodo p on p.id_periodo = a.id_periodo
              left join sigae.usuario r on r.id_usuario = a.id_responsable
             where a.id_actividad = %s
            """,
            (id_actividad,),
        ).fetchone()
        if actividad is None:
            raise ErrorSIGAE(404, "La actividad no existe", "SGN04")
        lista = conn.execute("select * from sigae.lista_grupo(%s)", (id_actividad,)).fetchall()
    return {"actividad": actividad, "lista": lista}


@router.put("/actividades/{id_actividad}/metricas", summary="Guardar asistencia y evidencia del grupo")
def guardar_metricas(id_actividad: int, body: CapturaLote, tareas: BackgroundTasks,
                     usuario: UsuarioActual = Depends(get_usuario_actual)):
    capturas = [c.model_dump() for c in body.capturas]
    antes = _estatus_actuales([c["id_inscripcion"] for c in capturas])
    with conexion_usuario(usuario.id_auth) as conn:
        validas = {
            f["id_inscripcion"]
            for f in conn.execute(
                "select id_inscripcion from sigae.inscripcion where id_actividad = %s", (id_actividad,)
            ).fetchall()
        }
        if any(c["id_inscripcion"] not in validas for c in capturas):
            raise ErrorSIGAE(422, "Hay alumnos que no pertenecen a esta actividad", "SGV02")
        resultados = conn.execute(
            "select * from sigae.guardar_metricas_lote(%s::jsonb)", (json.dumps(capturas),)
        ).fetchall()
    _avisar_creditos(tareas, antes, resultados)
    return {
        "guardados": sum(1 for r in resultados if r["guardado"]),
        "con_error": sum(1 for r in resultados if not r["guardado"]),
        "resultados": resultados,
    }


# ------------------------------------------------------------------ avisos de crédito
def _estatus_actuales(ids: list[int]) -> dict[int, str]:
    """Estatus del crédito ANTES de guardar, para avisar solo cuando cambia."""
    if not ids:
        return {}
    with conexion_sistema() as conn:
        filas = conn.execute(
            "select id_inscripcion, estatus_credito::text as e from sigae.avance_academico where id_inscripcion = any(%s)",
            (ids,),
        ).fetchall()
    return {f["id_inscripcion"]: f["e"] for f in filas}


def _avisar_creditos(tareas: BackgroundTasks, antes: dict[int, str], resultados: list[dict]) -> None:
    cambiaron = [r["id_inscripcion"] for r in resultados
                 if r["guardado"] and r["estatus_credito"] in ("Acreditado", "No acreditado")
                 and antes.get(r["id_inscripcion"]) != r["estatus_credito"]]
    if not cambiaron:
        return
    with conexion_sistema() as conn:
        filas = conn.execute(
            """select u.correo, u.nombre, a.nombre as actividad, av.estatus_credito::text as estatus,
                      round(av.porcentaje_asistencia)::int as asistencia
                 from sigae.inscripcion i
                 join sigae.usuario u on u.id_usuario = i.id_alumno
                 join sigae.actividad a on a.id_actividad = i.id_actividad
                 join sigae.avance_academico av on av.id_inscripcion = i.id_inscripcion
                where i.id_inscripcion = any(%s)""",
            (cambiaron,),
        ).fetchall()
    for f in filas:
        tareas.add_task(correo.aviso_credito, f["correo"], f["nombre"], f["actividad"], f["estatus"], f["asistencia"])


# ------------------------------------------------------------------ pasar lista por día
@router.get("/actividades/{id_actividad}/asistencia", summary="Lista para pasar asistencia de un día")
def lista_asistencia(id_actividad: int, fecha: date, usuario: UsuarioActual = Depends(get_usuario_actual)):
    with conexion_usuario(usuario.id_auth) as conn:
        lista = conn.execute("select * from sigae.lista_asistencia(%s, %s)", (id_actividad, fecha)).fetchall()
        dias = conn.execute("select * from sigae.dias_asistencia(%s)", (id_actividad,)).fetchall()
    return {"fecha": fecha, "lista": lista, "dias": dias}


@router.put("/actividades/{id_actividad}/asistencia", summary="Guardar el pase de lista de un día")
def pasar_lista(id_actividad: int, body: PaseDeLista, tareas: BackgroundTasks,
                usuario: UsuarioActual = Depends(get_usuario_actual)):
    lista = [p.model_dump() for p in body.lista]
    antes = _estatus_actuales([p["id_inscripcion"] for p in lista])
    with conexion_usuario(usuario.id_auth) as conn:
        resultados = conn.execute(
            "select * from sigae.pasar_lista(%s, %s, %s::jsonb)", (id_actividad, body.fecha, json.dumps(lista))
        ).fetchall()
    _avisar_creditos(tareas, antes, resultados)
    return {
        "guardados": sum(1 for r in resultados if r["guardado"]),
        "con_error": sum(1 for r in resultados if not r["guardado"]),
        "resultados": resultados,
    }
