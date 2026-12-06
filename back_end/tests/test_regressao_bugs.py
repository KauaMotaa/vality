"""Os bugs que existiam de verdade, cada um com seu teste.

Todo caso aqui **falhava** na versão anterior do sistema. São eles que
impedem a volta de cada um, e é por isso que este arquivo vem primeiro:
é a parte da suíte que paga o aluguel.
"""

from __future__ import annotations

from datetime import timedelta
from decimal import Decimal

from conftest import HOJE, dec
from models import MovimentacaoEstoque, TipoMovimentacao


# ------------------------------------------------------------------- 1 ----
def test_saida_negativa_nao_infla_o_estoque(cliente, criar_produto, criar_lote):
    """O pior dos bugs: saída negativa virava entrada.

    `if lote.quantidade_atual < quantidade` com quantidade = -5 e saldo
    10 dava `10 < -5` → falso, passava, e `saldo -= -5` **somava**.
    Resultado: HTTP 200 e estoque de 10 virando 15.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10")

    resposta = cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": -5})

    assert resposta.status_code == 422, resposta.text
    atual = cliente.get("/lotes").json()[0]
    assert dec(atual["quantidade_atual"]) == Decimal("10")


# ------------------------------------------------------------------- 2 ----
def test_saida_zero_nao_gera_movimentacao_fantasma(
    cliente, criar_produto, criar_lote
):
    produto = criar_produto()
    lote = criar_lote(produto["id"])

    resposta = cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": 0})

    assert resposta.status_code == 422
    movs = cliente.get(f"/lotes/{lote['id']}/movimentacoes").json()
    # só a ENTRADA do cadastro
    assert len(movs) == 1
    assert movs[0]["tipo"] == "entrada"


# ------------------------------------------------------------------- 3 ----
def test_entrada_com_quantidade_negativa_e_recusada(cliente, criar_produto):
    produto = criar_produto()
    resposta = cliente.post(
        f"/produtos/{produto['id']}/lotes",
        json={"quantidade_atual": "-20", "data_validade": str(HOJE)},
    )
    assert resposta.status_code == 422


# ------------------------------------------------------------------- 4 ----
def test_validade_absurda_e_recusada(cliente, criar_produto):
    """Erro de digitação no ano era aceito sem reclamar.

    `1990` criava lote eternamente vencido; `2206` criava lote que nunca
    vence e nunca aparece em alerta nenhum.
    """
    produto = criar_produto()

    passado = cliente.post(
        f"/produtos/{produto['id']}/lotes",
        json={"quantidade_atual": "5", "data_validade": "1990-01-01"},
    )
    futuro = cliente.post(
        f"/produtos/{produto['id']}/lotes",
        json={"quantidade_atual": "5", "data_validade": "2206-01-01"},
    )

    assert passado.status_code == 422
    assert futuro.status_code == 422


# ------------------------------------------------------------------- 5 ----
def test_codigo_de_barras_duplicado_devolve_409(cliente, criar_produto):
    """Antes a IntegrityError subia sem tratamento e o app recebia 500."""
    criar_produto(nome="Leite A", codigo_barras="7891000100103")

    resposta = cliente.post(
        "/produtos", json={"nome": "Leite B", "codigo_barras": "7891000100103"}
    )

    assert resposta.status_code == 409
    assert "Leite A" in resposta.json()["detail"]


# ------------------------------------------------------------------- 6 ----
def test_excluir_produto_preserva_o_historico(
    cliente, criar_produto, criar_lote, sessao
):
    """O defeito que contradizia a afirmação central do README.

    "apagar estoque nunca apaga histórico" — mas `db.delete(produto)`
    com `cascade="all, delete-orphan"` em cadeia levava os lotes **e as
    movimentações**. Verificado antes: 2 movimentações viravam 0.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="8")
    cliente.post(
        f"/lotes/{lote['id']}/saida",
        json={"quantidade": "8", "tipo": "saida_perda"},
    )

    antes = sessao.query(MovimentacaoEstoque).count()
    assert antes == 2  # entrada + perda

    resposta = cliente.delete(f"/produtos/{produto['id']}?forcar=true")
    assert resposta.status_code == 204

    sessao.expire_all()
    depois = sessao.query(MovimentacaoEstoque).count()
    assert depois == antes, "o histórico foi apagado junto com o produto"

    # e o produto sai das listagens
    assert cliente.get("/produtos").json() == []
    assert cliente.get(f"/produtos/{produto['id']}").status_code == 404


def test_perda_continua_no_relatorio_depois_de_excluir_o_produto(
    cliente, criar_produto, criar_lote
):
    """O teste que importa de verdade: o número não pode sumir.

    Preservar a linha no banco e o relatório continuar contando são
    coisas diferentes — é o relatório que o dono da loja olha.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"], quantidade="10", preco_custo="3.00")
    cliente.post(
        f"/lotes/{lote['id']}/saida",
        json={"quantidade": "10", "tipo": "saida_perda"},
    )

    perdas_antes = cliente.get("/relatorios/perdas").json()
    cliente.delete(f"/produtos/{produto['id']}?forcar=true")
    perdas_depois = cliente.get("/relatorios/perdas").json()

    assert perdas_antes == perdas_depois
    assert dec(perdas_depois[0]["valor_custo"]) == Decimal("30.00")


# ------------------------------------------------------------------- 7 ----
def test_lote_vencido_ha_muito_tempo_sai_do_alerta(
    cliente, criar_produto, criar_lote
):
    """Faltava limite inferior: lote vencido em 1990 aparecia pra sempre.

    O efeito prático era empurrar pra baixo o que ainda dava pra salvar.
    """
    produto = criar_produto()
    # DIAS_VENCIDO_MAX=30 no conftest
    recente = criar_lote(produto["id"], dias_para_vencer=-5)
    criar_lote(produto["id"], dias_para_vencer=-200)

    alertas = cliente.get("/alertas/vencendo").json()

    ids = {a["id"] for a in alertas}
    assert recente["id"] in ids
    assert len(alertas) == 1, "lote vencido há 200 dias não deveria alertar"


# ------------------------------------------------------------------- 8 ----
def test_dias_negativo_no_alerta_e_recusado(cliente):
    assert cliente.get("/alertas/vencendo?dias=-99999").status_code == 422
    assert cliente.get("/alertas/vencendo?dias=400").status_code == 422


# ------------------------------------------------------------------- 9 ----
def test_movimentacao_gravada_com_fuso(cliente, criar_produto, criar_lote, sessao):
    """`datetime.utcnow()` gravava ingênuo e o resto lia como hora local.

    Agora o tipo do banco recusa datetime sem fuso, então é impossível
    um horário ambíguo entrar por descuido.
    """
    produto = criar_produto()
    lote = criar_lote(produto["id"])
    cliente.post(f"/lotes/{lote['id']}/saida", json={"quantidade": "1"})

    mov = (
        sessao.query(MovimentacaoEstoque)
        .filter(MovimentacaoEstoque.tipo == TipoMovimentacao.SAIDA_VENDA)
        .one()
    )
    assert mov.data.tzinfo is not None, "datetime voltou sem fuso do banco"


def test_banco_recusa_datetime_ingenuo(sessao, criar_produto, criar_lote):
    """A proteção estrutural: não dá mais pra errar isso por descuido."""
    import pytest

    from models import MovimentacaoEstoque as M
    from models import OrigemMovimentacao

    with pytest.raises(Exception):
        sessao.add(
            M(
                lote_id=1,
                tipo=TipoMovimentacao.AJUSTE,
                origem=OrigemMovimentacao.MANUAL,
                quantidade=Decimal("1"),
                data=__import__("datetime").datetime(2026, 1, 1, 12, 0),  # ingênuo
            )
        )
        sessao.flush()
    sessao.rollback()


# ------------------------------------------------------------------ 10 ----
def test_entrada_e_movimentacao_na_mesma_transacao(
    cliente, criar_produto, sessao
):
    """Eram dois `commit()` seguidos.

    Se o segundo falhasse, sobrava lote em estoque sem nenhum registro
    de como ele apareceu — e o histórico deixava de fechar com o saldo.
    """
    produto = criar_produto()
    lote = cliente.post(
        f"/produtos/{produto['id']}/lotes",
        json={
            "quantidade_atual": "7",
            "data_validade": str(HOJE + timedelta(days=10)),
            "preco_custo": "2.50",
            "preco_venda": "5.00",
        },
    ).json()

    movs = (
        sessao.query(MovimentacaoEstoque)
        .filter(MovimentacaoEstoque.lote_id == lote["id"])
        .all()
    )
    assert len(movs) == 1
    assert movs[0].tipo == TipoMovimentacao.ENTRADA
    assert movs[0].quantidade == Decimal("7")
    # o preço fica congelado na movimentação, não só no lote
    assert movs[0].custo_unitario == Decimal("2.50")
    assert movs[0].venda_unitaria == Decimal("5.00")
