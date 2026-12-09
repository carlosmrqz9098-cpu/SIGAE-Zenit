"""Avisos por correo a los usuarios (Gmail por SMTP).

Se usan las variables SMTP_USUARIO y SMTP_CONTRASENA (contraseña de aplicación
de Gmail) configuradas en Vercel. Si no están, los avisos simplemente no se
mandan: la operación del usuario (inscribirse, guardar métricas...) nunca falla
por culpa del correo.
"""
import logging
import smtplib
import ssl
from email.message import EmailMessage

from app.core.config import get_settings

log = logging.getLogger("sigae.correo")


def correo_configurado() -> bool:
    s = get_settings()
    return bool(s.smtp_usuario and s.smtp_contrasena)


def enviar(para: str | None, asunto: str, cuerpo: str) -> bool:
    """Manda un correo de texto. Devuelve True si se envió."""
    if not para or not correo_configurado():
        log.info("Aviso por correo omitido (%s): %s", "sin destinatario" if not para else "SMTP sin configurar", asunto)
        return False
    s = get_settings()
    msg = EmailMessage()
    msg["Subject"] = f"SIGAE · {asunto}"
    msg["From"] = f"SIGAE · Servicios Extra-Escolares <{s.smtp_remitente or s.smtp_usuario}>"
    msg["To"] = para
    msg.set_content(
        f"{cuerpo}\n\nEntra a SIGAE: {s.url_app}\n\n"
        "Este es un aviso automático de SIGAE, Servicios Extra-Escolares del Instituto Tecnológico de Pachuca. "
        "No respondas a este correo."
    )
    try:
        with smtplib.SMTP_SSL(s.smtp_host, s.smtp_puerto, context=ssl.create_default_context(), timeout=15) as smtp:
            smtp.login(s.smtp_usuario, s.smtp_contrasena)
            smtp.send_message(msg)
        return True
    except Exception:  # el correo nunca debe tumbar la petición
        log.exception("No se pudo enviar el aviso por correo: %s", asunto)
        return False


# ------------------------------------------------------------------ avisos
def aviso_cuenta_aceptada(correo: str, nombre: str) -> None:
    enviar(correo, "Tu cuenta ya está activa",
           f"Hola, {nombre}:\n\nServicios Extra-Escolares aceptó tu cuenta. "
           "Ya puedes iniciar sesión en SIGAE y elegir tu actividad.")


def aviso_inscripcion(correo: str, nombre: str, actividad: str, horario: str, aula: str) -> None:
    enviar(correo, f"Te inscribiste a {actividad}",
           f"Hola, {nombre}:\n\nQuedaste inscrito en {actividad}.\n"
           f"Horario: {horario}\nLugar: {aula}\n\n"
           "Una vez inscrito debes terminar la actividad. Si tienes un caso especial, "
           "acude a Servicios Extra-Escolares.")


def aviso_baja(correo: str, nombre: str, actividad: str, motivo: str) -> None:
    enviar(correo, f"Se canceló tu inscripción en {actividad}",
           f"Hola, {nombre}:\n\nServicios Extra-Escolares canceló tu inscripción en {actividad}.\n"
           f"Motivo: {motivo}\n\n"
           "Si el periodo de inscripción sigue abierto, puedes inscribirte en otra actividad.")


def aviso_actividad_cancelada(correo: str, nombre: str, actividad: str) -> None:
    enviar(correo, f"La actividad {actividad} se canceló",
           f"Hola, {nombre}:\n\nServicios Extra-Escolares canceló la actividad {actividad}, así que tu inscripción "
           "quedó cancelada. El periodo de inscripción sigue abierto: entra a SIGAE y elige otra actividad.")


def aviso_credito(correo: str, nombre: str, actividad: str, estatus: str, asistencia) -> None:
    if estatus == "Acreditado":
        enviar(correo, f"Vas acreditado en {actividad}",
               f"Hola, {nombre}:\n\nCon los datos de tu docente, por ahora tu crédito de {actividad} aparece como "
               f"ACREDITADO (asistencia: {asistencia} %). Es preliminar: sigue asistiendo. "
               "Tu constancia estará disponible en SIGAE, en Mis inscripciones, cuando se cierre la actividad.")
    else:
        enviar(correo, f"Tu crédito de {actividad}",
               f"Hola, {nombre}:\n\nCon los datos que capturó tu docente, por ahora tu crédito de {actividad} "
               f"aparece como NO ACREDITADO (asistencia: {asistencia} %). "
               "Revisa en SIGAE qué te falta y, si crees que hay un error, habla con tu docente.")
