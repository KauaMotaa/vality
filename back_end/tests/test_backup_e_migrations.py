"""Backup e migrations — os dois riscos operacionais do projeto.

O backup era manual ("copie o estoque.db") com dado real acumulando
desde outubro. As migrations não existiam: `create_all` só cria tabela
que não existe, nunca adiciona coluna numa tabela já criada — então
qualquer mudança de schema exigiria mexer no SQLite da loja na mão.
"""

from __future__ import annotations

import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

import config
from services import backup as servico_backup


# ------------------------------------------------------------- backup ----
def test_backup_gera_copia_consistente(tmp_path, cliente, criar_produto):
    """Usa a API de backup do SQLite, não `shutil.copy`.

    Copiar o arquivo enquanto o servidor escreve pode gerar um backup
    corrompido justamente porque o processo está vivo.
    """
    criar_produto(nome="Iogurte Morango")

    from database import DATABASE_URL

    arquivo = servico_backup.fazer_backup(DATABASE_URL, destino=tmp_path)

    assert arquivo is not None and arquivo.exists()
    conexao = sqlite3.connect(arquivo)
    nomes = [r[0] for r in conexao.execute("select nome from produtos")]
    conexao.close()
    assert nomes == ["Iogurte Morango"]


def test_backup_ignora_banco_que_nao_e_arquivo(tmp_path):
    assert servico_backup.fazer_backup("postgresql://x/y", destino=tmp_path) is None
    assert servico_backup.fazer_backup("sqlite:///:memory:", destino=tmp_path) is None


def test_caminho_do_banco_entende_a_url():
    assert servico_backup.caminho_do_banco("postgresql://a/b") is None
    assert servico_backup.caminho_do_banco("sqlite:///:memory:") is None
    achado = servico_backup.caminho_do_banco("sqlite:///C:/loja/estoque.db")
    assert achado is not None and achado.name == "estoque.db"


def test_limpa_backups_antigos(tmp_path, monkeypatch):
    """Sem isso a pasta cresce pra sempre e, num PC de loja com disco
    apertado, o backup vira o problema em vez da solução."""
    monkeypatch.setenv("BACKUP_MANTER_DIAS", "7")

    antigo = tmp_path / f"{servico_backup.PREFIXO}2020-01-01_0000.db"
    antigo.write_bytes(b"x")
    velho_demais = (datetime.now() - timedelta(days=30)).timestamp()
    import os

    os.utime(antigo, (velho_demais, velho_demais))

    recente = tmp_path / f"{servico_backup.PREFIXO}2026-12-01_0000.db"
    recente.write_bytes(b"x")

    removidos = servico_backup._limpar_antigos(tmp_path)

    assert removidos == 1
    assert not antigo.exists()
    assert recente.exists()


def test_endpoint_de_backup(cliente, criar_produto, tmp_path, monkeypatch):
    monkeypatch.setenv("BACKUP_DIR", str(tmp_path))
    criar_produto()

    resposta = cliente.post("/admin/backup")

    assert resposta.status_code == 200, resposta.text
    assert resposta.json()["status"] == "ok"
    assert list(tmp_path.glob("estoque-*.db"))


# --------------------------------------------------------- migrations ----
def _migrar(url: str) -> None:
    """Roda as migrations num banco isolado, sem tocar no engine global."""
    import subprocess
    import sys

    back_end = Path(__file__).resolve().parent.parent
    codigo = "import database; database.migrar()"
    resultado = subprocess.run(
        [sys.executable, "-c", codigo],
        cwd=str(back_end),
        env={**__import__("os").environ, "DATABASE_URL": url},
        capture_output=True,
        text=True,
    )
    assert resultado.returncode == 0, resultado.stderr


def test_migration_cria_schema_em_banco_novo(tmp_path):
    destino = tmp_path / "novo.db"
    _migrar(f"sqlite:///{destino.as_posix()}")

    conexao = sqlite3.connect(destino)
    tabelas = {
        r[0] for r in conexao.execute("select name from sqlite_master where type='table'")
    }
    colunas_lote = {r[1] for r in conexao.execute("pragma table_info(lotes)")}
    conexao.close()

    assert {"produtos", "lotes", "movimentacoes_estoque",
            "notas_entrada", "itens_nota_entrada"} <= tabelas
    assert {"preco_venda", "ativo", "excluido_em", "atualizado_em"} <= colunas_lote


def test_migration_adota_banco_antigo_sem_perder_dado(tmp_path):
    """O caso que importa: o banco da loja tem dado real e **não** tem a
    tabela `alembic_version`.

    Rodar `upgrade head` nele direto tentaria criar tabelas que já
    existem. `migrar()` detecta isso e sela a baseline primeiro.
    """
    destino = tmp_path / "antigo.db"
    conexao = sqlite3.connect(destino)
    conexao.executescript(
        """
        CREATE TABLE produtos (
            id INTEGER NOT NULL, nome VARCHAR(120) NOT NULL,
            codigo_barras VARCHAR(64), categoria VARCHAR(60),
            unidade_medida VARCHAR(7) NOT NULL,
            estoque_minimo INTEGER NOT NULL, ativo BOOLEAN NOT NULL,
            criado_em DATETIME NOT NULL, PRIMARY KEY (id));
        CREATE UNIQUE INDEX ix_produtos_codigo_barras
            ON produtos (codigo_barras);
        CREATE TABLE lotes (
            id INTEGER NOT NULL, produto_id INTEGER NOT NULL,
            quantidade_atual INTEGER NOT NULL, data_entrada DATE NOT NULL,
            data_validade DATE NOT NULL, fornecedor VARCHAR(120),
            preco_custo NUMERIC(10, 2), criado_em DATETIME NOT NULL,
            PRIMARY KEY (id), FOREIGN KEY(produto_id) REFERENCES produtos (id));
        CREATE TABLE movimentacoes_estoque (
            id INTEGER NOT NULL, lote_id INTEGER NOT NULL,
            tipo VARCHAR(11) NOT NULL, origem VARCHAR(7) NOT NULL,
            quantidade INTEGER NOT NULL, data DATETIME NOT NULL,
            observacao VARCHAR(255), PRIMARY KEY (id),
            FOREIGN KEY(lote_id) REFERENCES lotes (id));

        INSERT INTO produtos VALUES
            (1,'Iogurte Morango',NULL,NULL,'UNIDADE',0,1,'2026-09-16 18:57:16');
        INSERT INTO lotes VALUES
            (1,1,12,'2026-09-16','2026-09-19',NULL,4.50,'2026-09-16 18:57:16');
        INSERT INTO movimentacoes_estoque VALUES
            (1,1,'ENTRADA','MANUAL',12,'2026-09-16 18:57:16',NULL);
        """
    )
    conexao.commit()
    conexao.close()

    _migrar(f"sqlite:///{destino.as_posix()}")

    conexao = sqlite3.connect(destino)
    assert conexao.execute("select count(*) from produtos").fetchone()[0] == 1
    assert conexao.execute("select count(*) from lotes").fetchone()[0] == 1
    assert conexao.execute("select count(*) from movimentacoes_estoque").fetchone()[0] == 1

    # `atualizado_em` herdou a data de criação, não "agora"
    atualizado, criado = conexao.execute(
        "select atualizado_em, criado_em from lotes where id=1"
    ).fetchone()
    assert atualizado == criado

    # a movimentação antiga herdou o custo do lote, pra o relatório
    # histórico ter valor em vez de zero
    custo = conexao.execute(
        "select custo_unitario from movimentacoes_estoque where id=1"
    ).fetchone()[0]
    assert float(custo) == 4.50

    # e o lote nasceu ativo
    assert conexao.execute("select ativo from lotes where id=1").fetchone()[0] == 1
    conexao.close()


def test_migration_e_idempotente(tmp_path):
    """Rodar duas vezes não pode quebrar — é o que acontece a cada
    restart do servidor na loja."""
    destino = tmp_path / "duas.db"
    url = f"sqlite:///{destino.as_posix()}"
    _migrar(url)
    _migrar(url)

    conexao = sqlite3.connect(destino)
    versao = conexao.execute("select version_num from alembic_version").fetchone()
    conexao.close()
    assert versao[0] == "0002_decimais_softdelete_nfe"
