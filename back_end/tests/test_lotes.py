"""Baixa parcial, decimal, FEFO, ajuste de inventário e PATCH.

A baixa parcial é o furo funcional nº 1 da versão anterior: o backend
aceitava `quantidade`, mas as telas mandavam sempre o saldo inteiro do
lote. "Vendi 3 dos 12" não tinha como ser registrado, e aí o saldo no
sistema descolava da prateleira — o que fazia o painel financeiro
mentir.
"""

from __future__ import annotations

from datetime import timedelta
from decimal import Decimal

from conftest import HOJE, dec


# ---------------------------------------------------------- parcial ----
def test_baixa_parcial(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="12")

    resposta = cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "3"})

    assert resposta.status_code == 200, resposta.text
    assert dec(resposta.json()["quantidade"]) == Decimal("3")
    restante = cliente.get("/lotes").json()[0]
    assert dec(restante["quantidade_atual"]) == Decimal("9")


def test_varias_baixas_parciais_fecham_com_o_saldo(
    cliente, criar_produto, criar_lote
):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    for _ in range(4):
        assert (
            cliente.post(
                f"/lotes/{lote['id']}/saida", json={"quantidade": "2.5"}
            ).status_code
            == 200
        )

    assert cliente.get("/lotes").json() == []  # zerou, sai da lista
    movs = cliente.get(f"/lotes/{lote['id']}/movimentacoes").json()
    saidas = [m for m in movs if m["tipo"] == "saida_venda"]
    assert sum(dec(m["quantidade"]) for m in saidas) == Decimal("10")


def test_baixa_acima_do_saldo_e_recusada(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5")

    resposta = cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "6"})

    assert resposta.status_code == 400
    assert "5" in resposta.json()["detail"]


def test_ajuste_nao_entra_como_saida(cliente, criar_produto, criar_lote):
    """`tipo` de saída só aceita venda ou perda.

    Lançar contagem de inventário como venda inventaria faturamento que
    não existiu e contamina o relatório de perdas.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"])

    resposta = cliente.post(
        f"/lotes/{lote['id']}/saida", json={"quantidade": "1", "tipo": "ajuste"}
    )
    assert resposta.status_code == 422


# ---------------------------------------------------------- decimal ----
def test_quantidade_decimal_para_granel(cliente, criar_produto, criar_lote):
    """1,5 kg de queijo não cabia em `int`.

    A pessoa era obrigada a arredondar, e o painel divergia da
    prateleira.
    """
    produto = criar_produto(nome="Queijo Minas", unidade_medida="kg")
    lote = criar_lote(produto["id"], quantidade="1.500", preco_custo="38.00")

    assert dec(lote["quantidade_atual"]) == Decimal("1.500")

    cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "0.750"})
    restante = cliente.get("/lotes").json()[0]
    assert dec(restante["quantidade_atual"]) == Decimal("0.750")


# ------------------------------------------------------------- FEFO ----
def test_fefo_consome_o_que_vence_antes(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    vence_depois = criar_lote(produto["id"], quantidade="10", dias_para_vencer=20)
    vence_antes = criar_lote(produto["id"], quantidade="4", dias_para_vencer=2)

    resposta = cliente.post(
        f"/produtos/{produto['id']}/saida", json={"quantidade": "6"}
    )

    assert resposta.status_code == 200, resposta.text
    movs = resposta.json()
    assert len(movs) == 2, "deveria atravessar dois lotes"
    assert movs[0]["lote_id"] == vence_antes["id"]
    assert dec(movs[0]["quantidade"]) == Decimal("4")
    assert movs[1]["lote_id"] == vence_depois["id"]
    assert dec(movs[1]["quantidade"]) == Decimal("2")


def test_fefo_recusa_antes_de_mexer_em_qualquer_lote(
    cliente, criar_produto, criar_lote
):
    """Checa o total primeiro, pra não deixar baixa pela metade."""
    produto = criar_produto()
    criar_lote(produto["id"], quantidade="3", dias_para_vencer=2)
    criar_lote(produto["id"], quantidade="2", dias_para_vencer=9)

    resposta = cliente.post(
        f"/produtos/{produto['id']}/saida", json={"quantidade": "10"}
    )

    assert resposta.status_code == 400
    saldos = {
        dec(l["quantidade_atual"]) for l in cliente.get("/lotes").json()
    }
    assert saldos == {Decimal("3"), Decimal("2")}, "mexeu no estoque mesmo recusando"


# ----------------------------------------------------------- ajuste ----
def test_ajuste_de_inventario_registra_a_diferenca(
    cliente, criar_produto, criar_lote
):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    resposta = cliente.post(
        f"/lotes/{lote['id']}/ajuste", json={"quantidade_contada": "7"}
    )

    assert resposta.status_code == 200, resposta.text
    corpo = resposta.json()
    assert corpo["tipo"] == "ajuste"
    assert dec(corpo["quantidade"]) == Decimal("3")
    assert "falta" in corpo["observacao"]
    assert dec(cliente.get("/lotes").json()[0]["quantidade_atual"]) == Decimal("7")


def test_ajuste_com_sobra(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    resposta = cliente.post(
        f"/lotes/{lote['id']}/ajuste", json={"quantidade_contada": "12"}
    )

    assert "sobra" in resposta.json()["observacao"]
    assert dec(cliente.get("/lotes").json()[0]["quantidade_atual"]) == Decimal("12")


def test_ajuste_que_confere_nao_gera_movimentacao(
    cliente, criar_produto, criar_lote
):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    resposta = cliente.post(
        f"/lotes/{lote['id']}/ajuste", json={"quantidade_contada": "10"}
    )

    assert resposta.status_code == 200
    assert resposta.json() is None
    assert len(cliente.get(f"/lotes/{lote['id']}/movimentacoes").json()) == 1


# ------------------------------------------------------------ PATCH ----
def test_corrigir_validade_do_lote(cliente, criar_produto, criar_lote):
    """A operação mais comum do dia a dia, e a que não existia.

    Digitou 2027 em vez de 2026? A única saída era excluir o lote — o
    que apagava o histórico dele junto.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], dias_para_vencer=5)
    nova = HOJE + timedelta(days=30)

    resposta = cliente.patch(
        f"/lotes/{lote['id']}", json={"data_validade": str(nova)}
    )

    assert resposta.status_code == 200, resposta.text
    assert resposta.json()["data_validade"] == str(nova)


def test_patch_de_lote_recusa_validade_absurda(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"])
    resposta = cliente.patch(
        f"/lotes/{lote['id']}", json={"data_validade": "2300-01-01"}
    )
    assert resposta.status_code == 422


def test_patch_nao_deixa_mexer_no_saldo(cliente, criar_produto, criar_lote):
    """Alterar saldo sem gerar movimentação quebraria a reconciliação
    entre histórico e estoque. Pra isso existe o endpoint de ajuste."""
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    cliente.patch(f"/lotes/{lote['id']}", json={"quantidade_atual": "999"})

    assert dec(cliente.get("/lotes").json()[0]["quantidade_atual"]) == Decimal("10")


# --------------------------------------------------- exclusão lógica ----
def test_excluir_lote_preserva_movimentacoes(
    cliente, criar_produto, criar_lote, sessao
):
    from models import MovimentacaoEstoque

    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5")
    cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "2"})

    assert cliente.delete(f"/lotes/{lote['id']}").status_code == 204

    sessao.expire_all()
    assert (
        sessao.query(MovimentacaoEstoque)
        .filter(MovimentacaoEstoque.lote_id == lote["id"])
        .count()
        == 2
    )
    assert cliente.get("/lotes").json() == []


def test_ler_lote_zerado_funciona(cliente, criar_produto, criar_lote):
    """Lote com saldo 0 é estado normal, não erro.

    A tela de detalhe do produto lista os zerados de propósito, pra
    deixar apagar lote antigo. O schema de leitura tinha herdado a
    validação de entrada (`quantidade > 0`), então ler qualquer lote
    zerado devolvia 500 — e essa é a tela mais usada depois da de
    alertas.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5")
    cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "5"})

    detalhe = cliente.get(f"/produtos/{produto['id']}/lotes")
    assert detalhe.status_code == 200, detalhe.text
    assert dec(detalhe.json()[0]["quantidade_atual"]) == Decimal("0")

    patch = cliente.patch(f"/lotes/{lote['id']}", json={"fornecedor": "Novo"})
    assert patch.status_code == 200, patch.text

    todos = cliente.get("/lotes?apenas_com_saldo=false")
    assert todos.status_code == 200, todos.text
    assert len(todos.json()) == 1


def test_excluir_produto_com_estoque_exige_forcar(
    cliente, criar_produto, criar_lote
):
    produto = criar_produto()
    criar_lote(produto["id"], quantidade="4")

    recusa = cliente.delete(f"/produtos/{produto['id']}")
    assert recusa.status_code == 409
    assert "4" in recusa.json()["detail"]

    assert cliente.delete(f"/produtos/{produto['id']}?forcar=true").status_code == 204
