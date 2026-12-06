"""Regra de "o que está vencendo".

Os testes de **limite exato** da janela são os mais importantes do
arquivo: é onde um erro de `<` vs `<=` passa despercebido por meses e só
aparece como "o aviso chegou um dia tarde", que ninguém reporta como
bug.
"""

from __future__ import annotations

from decimal import Decimal

from conftest import dec


def test_limite_exato_da_janela(cliente, criar_produto, criar_lote):
    """Vencendo em exatamente `dias` entra; um dia além, não."""
    produto = criar_produto()
    dentro = criar_lote(produto["id"], dias_para_vencer=14)
    criar_lote(produto["id"], dias_para_vencer=15)

    alertas = cliente.get("/alertas/vencendo?dias=14").json()

    assert [a["id"] for a in alertas] == [dentro["id"]]


def test_vence_hoje_entra_no_alerta(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], dias_para_vencer=0)

    alertas = cliente.get("/alertas/vencendo").json()

    assert [a["id"] for a in alertas] == [lote["id"]]
    assert alertas[0]["dias_para_vencer"] == 0


def test_vencido_ontem_entra_no_alerta(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    criar_lote(produto["id"], dias_para_vencer=-1)

    alertas = cliente.get("/alertas/vencendo").json()

    assert len(alertas) == 1
    assert alertas[0]["dias_para_vencer"] == -1


def test_lote_zerado_sai_do_alerta(cliente, criar_produto, criar_lote):
    """Dar baixa total tem que tirar o item da lista sem apagar nada."""
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5", dias_para_vencer=2)

    cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "5"})

    assert cliente.get("/alertas/vencendo").json() == []


def test_lote_excluido_sai_do_alerta(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], dias_para_vencer=2)

    cliente.delete(f"/lotes/{lote['id']}")

    assert cliente.get("/alertas/vencendo").json() == []


def test_alerta_traz_nome_do_produto(cliente, criar_produto, criar_lote):
    """Antes o app fazia duas chamadas e casava no celular.

    `/alertas/vencendo` + `/produtos`, em toda troca de aba e em todo
    reagendamento de notificação.
    """
    produto = criar_produto(nome="Iogurte Morango", unidade_medida="un")
    criar_lote(produto["id"], dias_para_vencer=3)

    alerta = cliente.get("/alertas/vencendo").json()[0]

    assert alerta["produto_nome"] == "Iogurte Morango"
    assert alerta["produto_unidade"] == "un"
    assert alerta["dias_para_vencer"] == 3


def test_ordem_por_urgencia(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    criar_lote(produto["id"], dias_para_vencer=10)
    criar_lote(produto["id"], dias_para_vencer=-2)
    criar_lote(produto["id"], dias_para_vencer=4)

    alertas = cliente.get("/alertas/vencendo").json()

    assert [a["dias_para_vencer"] for a in alertas] == [-2, 4, 10]


def test_janela_configuravel_por_parametro(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    criar_lote(produto["id"], dias_para_vencer=20)

    assert cliente.get("/alertas/vencendo?dias=14").json() == []
    assert len(cliente.get("/alertas/vencendo?dias=25").json()) == 1


# ----------------------------------------------------------- ruptura ----
def test_ruptura_usa_o_estoque_minimo(cliente, criar_produto, criar_lote):
    """`estoque_minimo` existia desde o primeiro commit e nunca tinha
    sido lido por ninguém — nem pelo backend, nem pelo app."""
    produto = criar_produto(nome="Leite Integral", estoque_minimo="10")
    criar_lote(produto["id"], quantidade="4")

    ruptura = cliente.get("/alertas/ruptura").json()

    assert len(ruptura) == 1
    assert ruptura[0]["produto_nome"] == "Leite Integral"
    assert dec(ruptura[0]["estoque_atual"]) == Decimal("4")
    assert dec(ruptura[0]["estoque_minimo"]) == Decimal("10")


def test_produto_acima_do_minimo_nao_aparece(cliente, criar_produto, criar_lote):
    produto = criar_produto(estoque_minimo="5")
    criar_lote(produto["id"], quantidade="20")

    assert cliente.get("/alertas/ruptura").json() == []


def test_produto_sem_minimo_definido_nao_aparece(cliente, criar_produto):
    """Mínimo 0 significa "não controlo ruptura deste item"."""
    criar_produto(estoque_minimo="0")
    assert cliente.get("/alertas/ruptura").json() == []


def test_produto_sem_nenhum_lote_conta_como_ruptura(cliente, criar_produto):
    """Estoque zerado é o caso mais grave de ruptura, e o mais fácil de
    esquecer numa query que só olha os lotes existentes."""
    criar_produto(nome="Farinha", estoque_minimo="3")

    ruptura = cliente.get("/alertas/ruptura").json()

    assert len(ruptura) == 1
    assert dec(ruptura[0]["estoque_atual"]) == Decimal("0")
