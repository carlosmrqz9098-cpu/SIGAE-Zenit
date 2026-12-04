"""Catálogo de actividades e inscripciones del alumno.

La inscripción la hace la función `sigae.inscribir`, que bloquea la fila de la
actividad (FOR UPDATE): dos alumnos nunca se llevan el mismo último lugar.
"""
from fastapi import APIRouter, BackgroundTasks, Depends, Query

from app.core import correo

from app.core.database import conexion_usuario
from app.core.seguridad import ALUMNO, UsuarioActual, get_usuario_actual, olvidar_usuario, requiere_rol
from app.schemas import MiSexo

router = APIRouter(prefix="/api", tags=["Alumno"])


@router.get("/catalogo", summary="Actividades del periodo con lugares disponibles")
def catalogo(buscar: str | None = Query(default=None, max_length=100),
             usuario: UsuarioActual = Depends(get_usuario_actual)):
    with conexion_usuario(usuario.id_auth) as conn:
        return conn.execute("select * from sigae.catalogo(%s)", (buscar or None,)).fetchall()


@router.get("/inscripciones", summary="Mis inscripciones y mi estatus de crédito")
def mis_inscripciones(usuario: UsuarioActual = Depends(requiere_rol(ALUMNO))):
    with conexion_usuario(usuario.id_auth) as conn:
        return conn.execute("select * from sigae.mis_inscripciones()").fetchall()


@router.post("/actividades/{id_actividad}/inscripcion", status_code=201, summary="Inscribirme a una actividad")
def inscribir(id_actividad: int, tareas: BackgroundTasks, usuario: UsuarioActual = Depends(requiere_rol(ALUMNO))):
    with conexion_usuario(usuario.id_auth) as conn:
        resultado = conn.execute("select * from sigae.inscribir(%s)", (id_actividad,)).fetchone()
        act = conn.execute(
            """select a.nombre, a.dias, to_char(a.hora_inicio, 'HH24:MI') as inicio,
                      to_char(a.hora_fin, 'HH24:MI') as fin, au.nombre as aula
                 from sigae.actividad a join sigae.aula au on au.id_aula = a.id_aula
                where a.id_actividad = %s""",
            (id_actividad,),
        ).fetchone()
    if act:
        tareas.add_task(correo.aviso_inscripcion, usuario.correo, usuario.nombre, act["nombre"],
                        f"{act['dias']} de {act['inicio']} a {act['fin']}", act["aula"])
    return resultado


@router.delete("/inscripciones/{id_inscripcion}", summary="Darme de baja de una actividad")
def cancelar(id_inscripcion: int, tareas: BackgroundTasks, usuario: UsuarioActual = Depends(requiere_rol(ALUMNO))):
    with conexion_usuario(usuario.id_auth) as conn:
        act = conn.execute(
            """select a.nombre from sigae.inscripcion i join sigae.actividad a on a.id_actividad = i.id_actividad
                where i.id_inscripcion = %s""",
            (id_inscripcion,),
        ).fetchone()
        resultado = conn.execute("select * from sigae.cancelar_inscripcion(%s)", (id_inscripcion,)).fetchone()
    if act:
        tareas.add_task(correo.aviso_baja, usuario.correo, usuario.nombre, act["nombre"])
    return resultado


@router.get("/inscripciones/{id_inscripcion}/constancia", summary="Datos de mi constancia de crédito acreditado")
def constancia(id_inscripcion: int, usuario: UsuarioActual = Depends(requiere_rol(ALUMNO))):
    with conexion_usuario(usuario.id_auth) as conn:
        return conn.execute("select * from sigae.mi_constancia(%s)", (id_inscripcion,)).fetchone()


@router.put("/mi-sexo", status_code=204, summary="Indicar si soy hombre o mujer (una sola vez)")
def poner_mi_sexo(body: MiSexo, usuario: UsuarioActual = Depends(requiere_rol(ALUMNO))):
    with conexion_usuario(usuario.id_auth) as conn:
        conn.execute("select sigae.poner_mi_sexo(%s)", (body.sexo,))
    olvidar_usuario(usuario.id_auth)
