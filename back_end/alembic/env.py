"""Ambiente do Alembic.

A URL do banco vem do `database.py`, não do `alembic.ini` — assim existe
um só lugar que decide onde fica o `estoque.db`.
"""

from __future__ import annotations

import os
import sys
from logging.config import fileConfig
from pathlib import Path

from alembic import context
from sqlalchemy import engine_from_config, pool

# O `back_end/` precisa estar no path pra `import models` funcionar
# quando o alembic é chamado pela linha de comando.
BASE_DIR = Path(__file__).resolve().parent.parent
if str(BASE_DIR) not in sys.path:
    sys.path.insert(0, str(BASE_DIR))

from models import Base  # noqa: E402

config_alembic = context.config

if config_alembic.config_file_name is not None:
    fileConfig(config_alembic.config_file_name)

target_metadata = Base.metadata


def _url() -> str:
    da_linha_de_comando = config_alembic.get_main_option("sqlalchemy.url")
    if da_linha_de_comando:
        return da_linha_de_comando
    if os.getenv("DATABASE_URL"):
        return os.environ["DATABASE_URL"]
    return f"sqlite:///{BASE_DIR / 'estoque.db'}"


def run_migrations_offline() -> None:
    context.configure(
        url=_url(),
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
        render_as_batch=True,
    )
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online() -> None:
    secao = config_alembic.get_section(config_alembic.config_ini_section) or {}
    secao["sqlalchemy.url"] = _url()

    conectavel = config_alembic.attributes.get("connection", None)
    if conectavel is None:
        conectavel = engine_from_config(
            secao, prefix="sqlalchemy.", poolclass=pool.NullPool
        )
        with conectavel.connect() as conexao:
            _rodar(conexao)
    else:
        _rodar(conectavel)


def _rodar(conexao) -> None:
    context.configure(
        connection=conexao,
        target_metadata=target_metadata,
        # Obrigatório pra SQLite: ALTER COLUMN e DROP CONSTRAINT não
        # existem lá, então o Alembic recria a tabela quando precisa.
        render_as_batch=True,
    )
    with context.begin_transaction():
        context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
