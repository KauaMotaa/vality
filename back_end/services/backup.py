"""Backup automático do banco.

Este era o maior risco operacional do projeto: o `COMO_INSTALAR.md`
dizia "copiar o `estoque.db` é o backup completo", o que é verdade — e
dependia de alguém lembrar de fazer isso, com dado real acumulando
desde outubro. Uma pasta corrompida ou um HD ruim apagava o histórico
inteiro da loja e não havia nada pra restaurar.

A cópia usa a **API de backup do próprio SQLite**, não `shutil.copy`.
Copiar o arquivo enquanto o servidor está escrevendo pode gerar um
backup corrompido justamente porque o processo está vivo; a API do
SQLite tira um retrato consistente com o banco em uso.
"""

from __future__ import annotations

import logging
import sqlite3
from datetime import datetime, timedelta
from pathlib import Path

import config

logger = logging.getLogger(__name__)

PREFIXO = "estoque-"
SUFIXO = ".db"


def caminho_do_banco(database_url: str) -> Path | None:
    """Extrai o caminho do arquivo de uma URL `sqlite:///...`.

    Devolve `None` quando não é SQLite — aí o backup é problema do
    servidor de banco, não nosso.
    """
    if not database_url.startswith("sqlite"):
        return None
    _, _, caminho = database_url.partition("///")
    caminho = caminho.split("?", 1)[0]
    if not caminho or caminho == ":memory:":
        return None
    return Path(caminho).resolve()


def fazer_backup(database_url: str, destino: Path | None = None) -> Path | None:
    """Gera uma cópia datada e apaga as antigas. Devolve o arquivo criado."""
    origem = caminho_do_banco(database_url)
    if origem is None:
        logger.info("Backup ignorado: banco não é SQLite em arquivo.")
        return None
    if not origem.exists():
        logger.warning("Backup ignorado: %s não existe ainda.", origem)
        return None

    pasta = destino or config.backup_dir()
    pasta.mkdir(parents=True, exist_ok=True)

    agora = datetime.now(config.FUSO_LOJA)
    arquivo = pasta / f"{PREFIXO}{agora:%Y-%m-%d_%H%M}{SUFIXO}"

    conexao_origem = sqlite3.connect(f"file:{origem}?mode=ro", uri=True)
    try:
        conexao_destino = sqlite3.connect(arquivo)
        try:
            conexao_origem.backup(conexao_destino)
        finally:
            conexao_destino.close()
    finally:
        conexao_origem.close()

    logger.info("Backup criado: %s (%.1f KB)", arquivo, arquivo.stat().st_size / 1024)
    _limpar_antigos(pasta)
    return arquivo


def _limpar_antigos(pasta: Path) -> int:
    """Apaga backup mais velho que `BACKUP_MANTER_DIAS`.

    Sem isso a pasta cresce pra sempre e, num PC de loja com disco
    apertado, o backup vira o problema em vez da solução.
    """
    manter = config.backup_manter_dias()
    if manter <= 0:
        return 0

    corte = datetime.now().timestamp() - timedelta(days=manter).total_seconds()
    removidos = 0
    for arquivo in pasta.glob(f"{PREFIXO}*{SUFIXO}"):
        try:
            if arquivo.stat().st_mtime < corte:
                arquivo.unlink()
                removidos += 1
        except OSError:
            logger.warning("Não consegui apagar o backup antigo %s", arquivo)
    if removidos:
        logger.info("%d backup(s) antigo(s) removido(s).", removidos)
    return removidos


def listar_backups(pasta: Path | None = None) -> list[Path]:
    pasta = pasta or config.backup_dir()
    if not pasta.exists():
        return []
    return sorted(pasta.glob(f"{PREFIXO}*{SUFIXO}"), reverse=True)
