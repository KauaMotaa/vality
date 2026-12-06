"""Quantidades decimais, exclusão lógica, auditoria com autor e NF-e.

O que muda e por quê:

* **Quantidade decimal** — `int` não registrava 1,5 kg de queijo nem
  0,75 l de azeite. Em SQLite a conversão é indolor (afinidade de tipo
  é dinâmica); em Postgres o `ALTER` é explícito, por isso o `if` de
  dialeto mais abaixo.
* **`ativo` / `excluido_em` no lote** — exclusão passa a ser lógica. O
  `DELETE` antigo tinha `cascade="all, delete-orphan"` em cadeia e
  apagava as movimentações junto, destruindo o histórico que o painel
  usa pra calcular perdas.
* **`preco_venda`** — permite calcular margem perdida, não só custo.
* **`autor` na movimentação** — um log de auditoria sem autor não
  audita nada, e são duas pessoas no mesmo balcão.
* **`custo_unitario` / `venda_unitaria` na movimentação** — congelam o
  preço no momento da baixa, pra corrigir o preço do lote depois não
  reescrever o valor de um relatório já fechado.
* **`notas_entrada` / `itens_nota_entrada`** — rascunho da NF-e
  importada.

Nada aqui apaga ou reescreve dado existente. As movimentações antigas
já estavam em UTC, que é o que o código novo também grava — então não
há conversão de fuso a fazer, só paramos de interpretar errado na
leitura.

Revision ID: 0002_decimais_softdelete_nfe
Revises: 0001_baseline
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0002_decimais_softdelete_nfe"
down_revision: Union[str, None] = "0001_baseline"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

QUANTIDADE = sa.Numeric(precision=12, scale=3)
DINHEIRO = sa.Numeric(precision=10, scale=2)

#: O SQLite recusa `ADD COLUMN ... NOT NULL DEFAULT CURRENT_TIMESTAMP`
#: ("Cannot add a column with non-constant default"), e a alternativa
#: seria recriar a tabela — com o dado real da loja dentro. Então a
#: coluna nasce com um default constante, que o `UPDATE` logo em
#: seguida substitui pela data real de cada registro. Depois disso o
#: ORM sempre preenche o campo, e esse valor nunca mais aparece.
_MARCADOR = sa.text("'1970-01-01 00:00:00'")


def _e_sqlite() -> bool:
    return op.get_bind().dialect.name == "sqlite"


def upgrade() -> None:
    # ------------------------------------------------------- produtos ----
    op.add_column("produtos", sa.Column("excluido_em", sa.DateTime(), nullable=True))
    op.add_column(
        "produtos",
        sa.Column(
            "atualizado_em", sa.DateTime(), nullable=False, server_default=_MARCADOR
        ),
    )
    op.execute("UPDATE produtos SET atualizado_em = criado_em")
    op.create_index("ix_produtos_ativo", "produtos", ["ativo"])

    # ---------------------------------------------------------- lotes ----
    op.add_column("lotes", sa.Column("preco_venda", DINHEIRO, nullable=True))
    op.add_column(
        "lotes",
        sa.Column(
            "ativo", sa.Boolean(), nullable=False, server_default=sa.text("1")
        ),
    )
    op.add_column("lotes", sa.Column("excluido_em", sa.DateTime(), nullable=True))
    op.add_column(
        "lotes",
        sa.Column(
            "atualizado_em", sa.DateTime(), nullable=False, server_default=_MARCADOR
        ),
    )
    op.execute("UPDATE lotes SET atualizado_em = criado_em")
    op.create_index("ix_lotes_produto_id", "lotes", ["produto_id"])
    op.create_index("ix_lotes_data_validade", "lotes", ["data_validade"])
    op.create_index("ix_lotes_ativo", "lotes", ["ativo"])

    # -------------------------------------------------- movimentações ----
    op.add_column(
        "movimentacoes_estoque", sa.Column("autor", sa.String(length=60), nullable=True)
    )
    op.add_column(
        "movimentacoes_estoque", sa.Column("custo_unitario", DINHEIRO, nullable=True)
    )
    op.add_column(
        "movimentacoes_estoque", sa.Column("venda_unitaria", DINHEIRO, nullable=True)
    )
    op.create_index("ix_movimentacoes_estoque_lote_id", "movimentacoes_estoque", ["lote_id"])
    op.create_index("ix_movimentacoes_estoque_tipo", "movimentacoes_estoque", ["tipo"])
    op.create_index("ix_movimentacoes_estoque_data", "movimentacoes_estoque", ["data"])

    # As movimentações antigas não têm preço congelado. Herdar do lote é
    # a melhor aproximação disponível e deixa o relatório histórico
    # com valor em vez de zero.
    op.execute(
        """
        UPDATE movimentacoes_estoque
           SET custo_unitario = (
                 SELECT preco_custo FROM lotes
                  WHERE lotes.id = movimentacoes_estoque.lote_id
               )
         WHERE custo_unitario IS NULL
        """
    )

    # ------------------------------------------- quantidades decimais ----
    # SQLite tem tipagem dinâmica: a coluna aceita 1.5 sem ALTER nenhum,
    # e reescrever a tabela só pra mudar a palavra "INTEGER" por
    # "NUMERIC" seria risco (recriar tabela com dado real dentro) sem
    # ganho. Em Postgres o ALTER é necessário e barato.
    if not _e_sqlite():
        op.alter_column(
            "produtos", "estoque_minimo", type_=QUANTIDADE, existing_nullable=False
        )
        op.alter_column(
            "lotes", "quantidade_atual", type_=QUANTIDADE, existing_nullable=False
        )
        op.alter_column(
            "movimentacoes_estoque",
            "quantidade",
            type_=QUANTIDADE,
            existing_nullable=False,
        )

    # ----------------------------------------------------------- NF-e ----
    op.create_table(
        "notas_entrada",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("chave", sa.String(length=60), nullable=True),
        sa.Column("numero", sa.String(length=20), nullable=True),
        sa.Column("serie", sa.String(length=10), nullable=True),
        sa.Column("fornecedor", sa.String(length=160), nullable=True),
        sa.Column("fornecedor_cnpj", sa.String(length=20), nullable=True),
        sa.Column("data_emissao", sa.Date(), nullable=True),
        sa.Column("valor_total", DINHEIRO, nullable=True),
        sa.Column("importada_em", sa.DateTime(), nullable=False),
        sa.Column("confirmada_em", sa.DateTime(), nullable=True),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("ix_notas_entrada_chave", "notas_entrada", ["chave"], unique=True)

    op.create_table(
        "itens_nota_entrada",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("nota_id", sa.Integer(), nullable=False),
        sa.Column("descricao", sa.String(length=160), nullable=False),
        sa.Column("codigo_barras", sa.String(length=64), nullable=True),
        sa.Column("codigo_fornecedor", sa.String(length=64), nullable=True),
        sa.Column("unidade", sa.String(length=10), nullable=True),
        sa.Column("quantidade", QUANTIDADE, nullable=False),
        sa.Column("valor_unitario", DINHEIRO, nullable=True),
        sa.Column("produto_id", sa.Integer(), nullable=True),
        sa.Column("data_validade", sa.Date(), nullable=True),
        sa.Column("preco_venda", DINHEIRO, nullable=True),
        sa.Column("ignorado", sa.Boolean(), nullable=False, server_default=sa.text("0")),
        sa.Column("lote_id", sa.Integer(), nullable=True),
        sa.ForeignKeyConstraint(["nota_id"], ["notas_entrada.id"]),
        sa.ForeignKeyConstraint(["produto_id"], ["produtos.id"]),
        sa.ForeignKeyConstraint(["lote_id"], ["lotes.id"]),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("ix_itens_nota_entrada_nota_id", "itens_nota_entrada", ["nota_id"])
    op.create_index(
        "ix_itens_nota_entrada_codigo_barras", "itens_nota_entrada", ["codigo_barras"]
    )


def downgrade() -> None:
    op.drop_index("ix_itens_nota_entrada_codigo_barras", table_name="itens_nota_entrada")
    op.drop_index("ix_itens_nota_entrada_nota_id", table_name="itens_nota_entrada")
    op.drop_table("itens_nota_entrada")
    op.drop_index("ix_notas_entrada_chave", table_name="notas_entrada")
    op.drop_table("notas_entrada")

    if not _e_sqlite():
        op.alter_column(
            "movimentacoes_estoque",
            "quantidade",
            type_=sa.Integer(),
            existing_nullable=False,
        )
        op.alter_column(
            "lotes", "quantidade_atual", type_=sa.Integer(), existing_nullable=False
        )
        op.alter_column(
            "produtos", "estoque_minimo", type_=sa.Integer(), existing_nullable=False
        )

    op.drop_index("ix_movimentacoes_estoque_data", table_name="movimentacoes_estoque")
    op.drop_index("ix_movimentacoes_estoque_tipo", table_name="movimentacoes_estoque")
    op.drop_index("ix_movimentacoes_estoque_lote_id", table_name="movimentacoes_estoque")
    op.drop_column("movimentacoes_estoque", "venda_unitaria")
    op.drop_column("movimentacoes_estoque", "custo_unitario")
    op.drop_column("movimentacoes_estoque", "autor")

    op.drop_index("ix_lotes_ativo", table_name="lotes")
    op.drop_index("ix_lotes_data_validade", table_name="lotes")
    op.drop_index("ix_lotes_produto_id", table_name="lotes")
    op.drop_column("lotes", "atualizado_em")
    op.drop_column("lotes", "excluido_em")
    op.drop_column("lotes", "ativo")
    op.drop_column("lotes", "preco_venda")

    op.drop_index("ix_produtos_ativo", table_name="produtos")
    op.drop_column("produtos", "atualizado_em")
    op.drop_column("produtos", "excluido_em")
