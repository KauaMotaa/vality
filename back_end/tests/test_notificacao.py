"""Montagem do e-mail de alerta.

Lógica pura, sem rede e sem banco — o tipo de coisa que é barato testar
e cara de descobrir quebrada, porque o sintoma é "o e-mail chegou
estranho" e ninguém reporta isso como bug.
"""

from __future__ import annotations

from datetime import date, timedelta
from decimal import Decimal

import pytest

from models import Lote, Produto, UnidadeMedida
from services.notificacao import moeda, montar_corpo, quantidade

HOJE = date(2026, 6, 15)


def _lote(nome="Iogurte", dias=3, qtd="10", custo="2.00", venda="5.00"):
    produto = Produto(nome=nome, unidade_medida=UnidadeMedida.UNIDADE)
    lote = Lote(
        produto_id=1,
        quantidade_atual=Decimal(qtd),
        data_validade=HOJE + timedelta(days=dias),
        preco_custo=Decimal(custo) if custo else None,
        preco_venda=Decimal(venda) if venda else None,
    )
    lote.produto = produto
    return lote


# ------------------------------------------------------------ formato ----
@pytest.mark.parametrize(
    ("valor", "esperado"),
    [
        (Decimal("0"), "R$ 0,00"),
        (Decimal("4.5"), "R$ 4,50"),
        (Decimal("1234.56"), "R$ 1.234,56"),
        (Decimal("1234567.89"), "R$ 1.234.567,89"),
        (Decimal("-12.30"), "-R$ 12,30"),
        (None, "—"),
    ],
)
def test_moeda(valor, esperado):
    """Antes a formatação era um `str.replace` no HTML pronto, trocando
    ponto por vírgula no fim da função — bastava um valor de linha
    coincidir com o total pra ele ser reescrito também."""
    assert moeda(valor) == esperado


@pytest.mark.parametrize(
    ("valor", "esperado"),
    [
        (Decimal("3"), "3"),
        (Decimal("3.000"), "3"),
        (Decimal("1.500"), "1,5"),
        (Decimal("0.750"), "0,75"),
    ],
)
def test_quantidade_sem_zeros_pendurados(valor, esperado):
    assert quantidade(valor) == esperado


# -------------------------------------------------------------- texto ----
@pytest.mark.parametrize(
    ("dias", "trecho"),
    [
        (-3, "VENCIDO há 3 dia(s)"),
        (-1, "VENCIDO há 1 dia(s)"),
        (0, "Vence HOJE"),
        (1, "Vence amanhã"),
        (7, "Vence em 7 dias"),
    ],
)
def test_situacao_por_dias(dias, trecho):
    corpo = montar_corpo([_lote(dias=dias)], hoje=HOJE)
    assert trecho in corpo


def test_ordena_por_urgencia():
    corpo = montar_corpo(
        [_lote(nome="Tranquilo", dias=10), _lote(nome="Urgente", dias=-2)],
        hoje=HOJE,
    )
    assert corpo.index("Urgente") < corpo.index("Tranquilo")


def test_mostra_margem_perdida():
    # 10 x (5,00 - 2,00) = 30,00
    corpo = montar_corpo([_lote(qtd="10", custo="2.00", venda="5.00")], hoje=HOJE)
    assert "R$ 20,00" in corpo  # custo
    assert "R$ 50,00" in corpo  # venda
    assert "R$ 30,00" in corpo  # margem


# ----------------------------------------------------------- segurança ----
def test_nome_de_produto_e_escapado():
    """O nome é digitado por pessoas e era interpolado cru no HTML.

    Um produto chamado `Leite <b>` quebrava o layout do e-mail; um nome
    mal-intencionado faria pior.
    """
    corpo = montar_corpo(
        [_lote(nome='Leite <script>alert("x")</script> & Cia')], hoje=HOJE
    )

    assert "<script>" not in corpo
    assert "&lt;script&gt;" in corpo
    assert "&amp; Cia" in corpo


def test_lote_sem_preco_nao_quebra():
    corpo = montar_corpo([_lote(custo=None, venda=None)], hoje=HOJE)
    assert "—" in corpo
