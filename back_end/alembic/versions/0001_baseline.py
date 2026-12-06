"""Baseline: o schema como ele estava antes do hardening.

Esta revisão existe por um motivo específico: o banco da loja já tem
dado real e **não** tem a tabela `alembic_version`. Rodar
`upgrade head` nele direto tentaria criar tabelas que já existem.

Então `database.migrar()` detecta esse caso e sela (`stamp`) o banco
nesta revisão antes de migrar pra frente. Num banco novo, ela roda
normalmente e cria o schema antigo, que a 0002 então evolui.

Revision ID: 0001_baseline
Revises:
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0001_baseline"
down_revision: Union[str, None] = None
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "produtos",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("nome", sa.String(length=120), nullable=False),
        sa.Column("codigo_barras", sa.String(length=64), nullable=True),
        sa.Column("categoria", sa.String(length=60), nullable=True),
        sa.Column("unidade_medida", sa.String(length=7), nullable=False),
        sa.Column("estoque_minimo", sa.Integer(), nullable=False),
        sa.Column("ativo", sa.Boolean(), nullable=False),
        sa.Column("criado_em", sa.DateTime(), nullable=False),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index(
        "ix_produtos_codigo_barras", "produtos", ["codigo_barras"], unique=True
    )

    op.create_table(
        "lotes",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("produto_id", sa.Integer(), nullable=False),
        sa.Column("quantidade_atual", sa.Integer(), nullable=False),
        sa.Column("data_entrada", sa.Date(), nullable=False),
        sa.Column("data_validade", sa.Date(), nullable=False),
        sa.Column("fornecedor", sa.String(length=120), nullable=True),
        sa.Column("preco_custo", sa.Numeric(precision=10, scale=2), nullable=True),
        sa.Column("criado_em", sa.DateTime(), nullable=False),
        sa.ForeignKeyConstraint(["produto_id"], ["produtos.id"]),
        sa.PrimaryKeyConstraint("id"),
    )

    op.create_table(
        "movimentacoes_estoque",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("lote_id", sa.Integer(), nullable=False),
        sa.Column("tipo", sa.String(length=11), nullable=False),
        sa.Column("origem", sa.String(length=7), nullable=False),
        sa.Column("quantidade", sa.Integer(), nullable=False),
        sa.Column("data", sa.DateTime(), nullable=False),
        sa.Column("observacao", sa.String(length=255), nullable=True),
        sa.ForeignKeyConstraint(["lote_id"], ["lotes.id"]),
        sa.PrimaryKeyConstraint("id"),
    )


def downgrade() -> None:
    op.drop_table("movimentacoes_estoque")
    op.drop_table("lotes")
    op.drop_index("ix_produtos_codigo_barras", table_name="produtos")
    op.drop_table("produtos")
