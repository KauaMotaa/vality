"""Agendador dos jobs diários: alerta de validade e backup.

Roda dentro do próprio FastAPI (APScheduler em background), então não
precisa de cron nem de outro processo: subiu o servidor, os jobs estão
de pé.
"""

from __future__ import annotations

import logging

from apscheduler.schedulers.background import BackgroundScheduler
from apscheduler.triggers.cron import CronTrigger

import config
from database import DATABASE_URL, SessionLocal
from services.backup import fazer_backup
from services.notificacao import enviar_alerta_validade

logger = logging.getLogger(__name__)
_scheduler: BackgroundScheduler | None = None


def _job_alerta() -> None:
    db = SessionLocal()
    try:
        enviar_alerta_validade(db)
    except Exception:
        # Exceção que escapa de um job derruba o job, não o processo — e
        # o APScheduler não tenta de novo até o próximo horário. Logar
        # aqui é o que permite descobrir isso olhando o log, em vez de
        # notar semanas depois que o e-mail parou de chegar.
        logger.exception("Job de alerta de validade falhou")
    finally:
        db.close()


def _job_backup() -> None:
    try:
        fazer_backup(DATABASE_URL)
    except Exception:
        logger.exception("Job de backup falhou")


def iniciar_agendador() -> None:
    global _scheduler
    if _scheduler is not None:
        return

    hora_alerta, minuto_alerta = config.hora_disparo()
    hora_backup, minuto_backup = config.backup_hora()

    _scheduler = BackgroundScheduler(timezone=config.FUSO_LOJA)
    _scheduler.add_job(
        _job_alerta,
        trigger=CronTrigger(hour=hora_alerta, minute=minuto_alerta),
        id="alerta_validade_diario",
        replace_existing=True,
        # Se o PC estava desligado na hora do disparo, manda quando
        # ligar — desde que não tenha passado muito. PC de loja desliga.
        misfire_grace_time=3600,
        coalesce=True,
    )
    _scheduler.add_job(
        _job_backup,
        trigger=CronTrigger(hour=hora_backup, minute=minuto_backup),
        id="backup_diario",
        replace_existing=True,
        misfire_grace_time=6 * 3600,
        coalesce=True,
    )
    _scheduler.start()
    logger.info(
        "Agendador ativo — alerta às %02d:%02d, backup às %02d:%02d (%s)",
        hora_alerta, minuto_alerta, hora_backup, minuto_backup, config.FUSO_LOJA,
    )


def parar_agendador() -> None:
    global _scheduler
    if _scheduler is not None:
        _scheduler.shutdown(wait=False)
        _scheduler = None
