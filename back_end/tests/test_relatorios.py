"""Painel financeiro e histórico de perdas.

O teste de fuso horário aqui é o mais valioso do arquivo: é o tipo de
erro que não aparece em nenhum lugar até alguém conferir o relatório do
mês contra o caderno — e aí já são meses de número errado.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from decimal import Decimal
from zoneinfo import ZoneInfo

from conftest import dec
from models import MovimentacaoEstoque, OrigemMovimentacao, TipoMovimentacao

SAO_PAULO = ZoneInfo("America/Sao_Paulo")


# ------------------------------------------------------------- painel ----
def test_painel_separa_em_risco_de_vencido(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    criar_lote(produto["id"], quantidade="10", dias_para_vencer=5,
               preco_custo="2.00", preco_venda="5.00")
    criar_lote(produto["id"], quantidade="4", dias_para_vencer=-3,
               preco_custo="3.00", preco_venda="7.00")
    criar_lote(produto["id"], quantidade="2", dias_para_vencer=90,
               preco_custo="10.00", preco_venda="20.00")

    painel = cliente.get("/relatorios/painel").json()

    assert dec(painel["valor_em_risco"]) == Decimal("20.00")   # 10 x 2
    assert dec(painel["valor_vencido"]) == Decimal("12.00")    # 4 x 3
    assert dec(painel["valor_em_estoque"]) == Decimal("52.00")  # 20+12+20
    assert painel["qtd_lotes_em_risco"] == 1
    assert painel["qtd_lotes_vencidos"] == 1


def test_painel_calcula_margem_perdida(cliente, criar_produto, criar_lote):
    """O número que o dono da loja quer ouvir.

    Custo perdido é o que saiu do bolso; margem perdida é o que deixou
    de entrar — e é sempre maior. O sistema só sabia calcular o
    primeiro, que subestima o tamanho do problema.
    """
    produto = criar_produto()
    criar_lote(produto["id"], quantidade="10", dias_para_vencer=3,
               preco_custo="4.00", preco_venda="9.00")

    painel = cliente.get("/relatorios/painel").json()

    assert dec(painel["valor_em_risco"]) == Decimal("40.00")
    assert dec(painel["venda_em_risco"]) == Decimal("90.00")
    assert dec(painel["margem_em_risco"]) == Decimal("50.00")


def test_painel_conta_lotes_sem_preco(cliente, criar_produto, criar_lote):
    """O "aviso de honestidade": mostrar que o número está incompleto em
    vez de exibir um total parcial como se fosse completo."""
    produto = criar_produto()
    criar_lote(produto["id"], preco_custo=None, preco_venda=None)
    criar_lote(produto["id"], preco_custo="5.00", preco_venda=None)

    painel = cliente.get("/relatorios/painel").json()

    assert painel["lotes_sem_custo"] == 1
    assert painel["lotes_sem_preco_venda"] == 2


def test_painel_ignora_lote_zerado_e_excluido(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    zerado = criar_lote(produto["id"], quantidade="5", preco_custo="1.00")
    excluido = criar_lote(produto["id"], quantidade="5", preco_custo="1.00")

    cliente.post(f"/lotes/{zerado['id']}/saida", json={"quantidade": "5"})
    cliente.delete(f"/lotes/{excluido['id']}")

    painel = cliente.get("/relatorios/painel").json()
    assert dec(painel["valor_em_estoque"]) == Decimal("0.00")


def test_painel_usa_a_mesma_janela_do_alerta(cliente, criar_produto, criar_lote):
    """A regra de "em risco" ficava duplicada entre o painel e a tela de
    alertas, e as duas já tinham divergido na janela de dias."""
    produto = criar_produto()
    criar_lote(produto["id"], dias_para_vencer=14, preco_custo="1.00")

    painel = cliente.get("/relatorios/painel").json()
    alertas = cliente.get("/alertas/vencendo").json()

    assert painel["janela_dias"] == 14
    assert painel["qtd_lotes_em_risco"] == len(alertas)


# ------------------------------------------------------------- perdas ----
def test_perdas_agrupadas_por_mes(cliente, criar_produto, criar_lote):
    """O README prometia esse número desde o começo e nenhuma rota o lia."""
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10", preco_custo="3.00",
                      preco_venda="8.00")

    cliente.post(
        f"/lotes/{lote['id']}/saida",
        json={"quantidade": "10", "tipo": "saida_perda"},
    )

    perdas = cliente.get("/relatorios/perdas").json()

    assert len(perdas) == 1
    assert dec(perdas[0]["valor_custo"]) == Decimal("30.00")
    assert dec(perdas[0]["valor_venda"]) == Decimal("80.00")
    assert dec(perdas[0]["quantidade"]) == Decimal("10")


def test_venda_nao_conta_como_perda(cliente, criar_produto, criar_lote):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10", preco_custo="3.00")

    cliente.post(
        f"/lotes/{lote['id']}/saida",
        json={"quantidade": "10", "tipo": "saida_venda"},
    )

    assert cliente.get("/relatorios/perdas").json() == []


def test_perda_as_22h_fica_no_mes_certo(
    cliente, criar_produto, criar_lote, sessao
):
    """O bug de fuso, no caso que o expõe.

    O banco guarda UTC. Uma perda registrada às 22h de 31 de janeiro no
    horário de Brasília é 01 de fevereiro às 01h em UTC. Agrupar por mês
    direto no SQL jogaria essa perda em fevereiro — e o relatório de
    janeiro sairia menor que o caderno da loja, todo mês, sem ninguém
    saber por quê.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5", preco_custo="2.00")

    virada_local = datetime(2026, 1, 31, 22, 0, tzinfo=SAO_PAULO)
    assert virada_local.astimezone(timezone.utc).month == 2  # confirma o cenário

    sessao.add(
        MovimentacaoEstoque(
            lote_id=lote["id"],
            tipo=TipoMovimentacao.SAIDA_PERDA,
            origem=OrigemMovimentacao.MANUAL,
            quantidade=Decimal("5"),
            data=virada_local,
            custo_unitario=Decimal("2.00"),
        )
    )
    sessao.commit()

    perdas = cliente.get("/relatorios/perdas?meses=120").json()
    janeiro = [p for p in perdas if (p["ano"], p["mes"]) == (2026, 1)]

    assert janeiro, f"perda caiu no mês errado: {[(p['ano'], p['mes']) for p in perdas]}"
    assert dec(janeiro[0]["valor_custo"]) == Decimal("10.00")


def test_perdas_respeita_a_janela_de_meses(
    cliente, criar_produto, criar_lote, sessao
):
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="5", preco_custo="2.00")

    antiga = datetime.now(SAO_PAULO) - timedelta(days=400)
    sessao.add(
        MovimentacaoEstoque(
            lote_id=lote["id"],
            tipo=TipoMovimentacao.SAIDA_PERDA,
            origem=OrigemMovimentacao.MANUAL,
            quantidade=Decimal("5"),
            data=antiga,
            custo_unitario=Decimal("2.00"),
        )
    )
    sessao.commit()

    assert cliente.get("/relatorios/perdas?meses=12").json() == []
    assert len(cliente.get("/relatorios/perdas?meses=24").json()) == 1


def test_perda_usa_o_preco_congelado_na_baixa(
    cliente, criar_produto, criar_lote
):
    """Corrigir o preço do lote depois não pode reescrever um relatório
    já fechado."""
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10", preco_custo="3.00")

    cliente.post(
        f"/lotes/{lote['id']}/saida",
        json={"quantidade": "10", "tipo": "saida_perda"},
    )
    cliente.patch(f"/lotes/{lote['id']}", json={"preco_custo": "99.00"})

    perdas = cliente.get("/relatorios/perdas").json()
    assert dec(perdas[0]["valor_custo"]) == Decimal("30.00")
