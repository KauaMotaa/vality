from __future__ import annotations

import logging
import os
from collections.abc import Generator
from pathlib import Path

from sqlalchemy import create_engine, event, inspect
from sqlalchemy.orm import Session, sessionmaker

from models import Base

logger = logging.getLogger(__name__)

BASE_DIR = Path(__file__).resolve().parent

#: O caminho padrão é **absoluto**, apoiado na pasta deste arquivo.
#: Antes era `sqlite:///./estoque.db`, relativo ao diretório de trabalho
#: — e era exatamente a pegadinha documentada no COMO_INSTALAR: se o
#: Agendador de Tarefas subisse o servidor sem o campo "Iniciar em"
#: preenchido, o SQLite criava um `estoque.db` vazio em outro lugar e
#: parecia que todos os produtos tinham desaparecido. Com caminho
#: absoluto, não importa de onde o processo é iniciado.
DATABASE_URL = os.getenv("DATABASE_URL") or f"sqlite:///{BASE_DIR / 'estoque.db'}"

_e_sqlite = DATABASE_URL.startswith("sqlite")
connect_args = {"check_same_thread": False, "timeout": 15} if _e_sqlite else {}

engine = create_engine(DATABASE_URL, connect_args=connect_args, future=True)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


@event.listens_for(engine, "connect")
def _configurar_sqlite(dbapi_connection, connection_record):
    """WAL + chaves estrangeiras + espera em vez de erro imediato.

    * **WAL**: no modo padrão (`journal_mode=DELETE`) uma escrita trava
      todas as leituras. Com dois celulares consultando e o PC
      escrevendo, isso aparece como "Erro ao listar produtos" na tela.
      No WAL, leitura e escrita não se bloqueiam.
    * **busy_timeout**: em vez de devolver `database is locked` na hora,
      espera o outro terminar.
    * **foreign_keys**: o SQLite ignora FK por padrão. Sem isso, nada
      impede uma movimentação apontando pra um lote que não existe.
    """
    if not _e_sqlite:
        return
    cursor = dbapi_connection.cursor()
    try:
        cursor.execute("PRAGMA journal_mode=WAL")
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.execute("PRAGMA busy_timeout=15000")
        cursor.execute("PRAGMA synchronous=NORMAL")
    finally:
        cursor.close()


def get_db() -> Generator[Session, None, None]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def criar_tabelas() -> None:
    """Cria o schema direto pelos modelos. Usado só nos testes.

    Em produção quem manda é o Alembic (`migrar()`): o banco da loja tem
    dado real desde outubro e `create_all` só sabe criar tabela que não
    existe — nunca adiciona uma coluna nova numa tabela já criada.
    """
    Base.metadata.create_all(bind=engine)


# ---------------------------------------------------------- migrations ----

#: Revisão que representa o schema como ele estava antes deste trabalho.
#: Um banco que já existe é "selado" nela antes de migrar pra frente.
REVISAO_BASELINE = "0001_baseline"


def migrar() -> None:
    """Deixa o banco na última versão, sozinho, no start do servidor.

    Rodar a migration no start (em vez de pedir pra alguém executar
    `alembic upgrade head` na mão) é uma decisão sobre **este** modelo de
    implantação: o servidor roda num PC de mercado, atualizado por quem
    copia uma pasta nova por cima da antiga. Qualquer passo manual de
    migração seria esquecido, e o sintoma apareceria como erro de coluna
    inexistente no meio do expediente.

    O detalhe que faz isso funcionar no banco que já está em uso: ele
    tem as tabelas mas não tem `alembic_version`. Rodar `upgrade head`
    direto tentaria criar tabela que já existe e quebraria. Então,
    quando detectamos esse caso, selamos a baseline primeiro.
    """
    from alembic import command
    from alembic.config import Config
    from alembic.runtime.migration import MigrationContext

    cfg = Config(str(BASE_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BASE_DIR / "alembic"))
    cfg.set_main_option("sqlalchemy.url", DATABASE_URL)

    with engine.connect() as conexao:
        contexto = MigrationContext.configure(conexao)
        revisao_atual = contexto.get_current_revision()
        tabelas = set(inspect(conexao).get_table_names())

    if revisao_atual is None and "produtos" in tabelas:
        logger.warning(
            "Banco existente sem controle de versão — selando em %s antes "
            "de migrar.",
            REVISAO_BASELINE,
        )
        command.stamp(cfg, REVISAO_BASELINE)

    command.upgrade(cfg, "head")
    logger.info("Banco na última versão do schema.")
