"""Os números do painel e o histórico de perdas.

Antes isso vivia no app: ele baixava **todos** os lotes e somava no
celular. Dois problemas. O cálculo de "em risco" ficou duplicado entre o
painel e a tela de alertas e os dois já tinham divergido na janela de
dias; e o histórico de perdas, que o README prometia ("quanto foi
perdido por vencimento ao longo do tempo"), simplesmente não existia —
o dado estava em `MovimentacaoEstoque` e nenhuma rota o lia.
"""

from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, timedelta
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

import config
from models import Lote, MovimentacaoEstoque, TipoMovimentacao
from schemas import PerdaMensal, ResumoPainel

_CENTAVO = Decimal("0.01")


def resumo_painel(db: Session, dias: int | None = None) -> ResumoPainel:
    """Fotografia do estoque em dinheiro, a custo e a preço de venda."""
    dias = config.dias_alerta() if dias is None else dias
    hoje = date.today()
    limite = hoje + timedelta(days=dias)

    lotes = list(
        db.scalars(
            select(Lote)
            .where(Lote.ativo.is_(True))
            .where(Lote.quantidade_atual > 0)
        )
    )

    custo_risco = custo_vencido = custo_total = Decimal("0")
    venda_risco = venda_vencida = Decimal("0")
    qtd_risco = qtd_vencidos = 0
    sem_custo = sem_venda = 0

    for lote in lotes:
        if lote.preco_custo is None:
            sem_custo += 1
        if lote.preco_venda is None:
            sem_venda += 1

        valor_custo = lote.valor_custo
        valor_venda = lote.valor_venda
        custo_total += valor_custo

        if lote.data_validade < hoje:
            custo_vencido += valor_custo
            venda_vencida += valor_venda
            qtd_vencidos += 1
        elif lote.data_validade <= limite:
            custo_risco += valor_custo
            venda_risco += valor_venda
            qtd_risco += 1

    return ResumoPainel(
        valor_em_risco=custo_risco.quantize(_CENTAVO),
        valor_vencido=custo_vencido.quantize(_CENTAVO),
        valor_em_estoque=custo_total.quantize(_CENTAVO),
        venda_em_risco=venda_risco.quantize(_CENTAVO),
        venda_vencida=venda_vencida.quantize(_CENTAVO),
        # O número que o dono da loja quer ouvir. Custo perdido é o que
        # saiu do bolso; margem perdida é o que deixou de entrar, e é
        # sempre maior — é ele que mede o tamanho real do problema.
        margem_em_risco=(venda_risco - custo_risco).quantize(_CENTAVO),
        qtd_lotes_em_risco=qtd_risco,
        qtd_lotes_vencidos=qtd_vencidos,
        lotes_sem_custo=sem_custo,
        lotes_sem_preco_venda=sem_venda,
        janela_dias=dias,
    )


def perdas_mensais(db: Session, meses: int = 12) -> list[PerdaMensal]:
    """Perdas por vencimento, mês a mês, no fuso da loja.

    O agrupamento é feito em Python de propósito. O banco guarda tudo em
    UTC; agrupar por mês direto no SQL colocaria uma baixa feita às 22h
    de 31 de janeiro dentro de fevereiro. Com algumas dezenas de
    movimentações por dia, trazer e agrupar aqui custa nada e sai certo.
    """
    if meses < 1:
        meses = 1
    corte = _inicio_do_mes(date.today(), meses - 1)

    movimentacoes = list(
        db.scalars(
            select(MovimentacaoEstoque)
            .where(MovimentacaoEstoque.tipo == TipoMovimentacao.SAIDA_PERDA)
            .order_by(MovimentacaoEstoque.data.asc())
        )
    )

    acumulado: dict[tuple[int, int], dict] = defaultdict(
        lambda: {
            "valor_custo": Decimal("0"),
            "valor_venda": Decimal("0"),
            "quantidade": Decimal("0"),
            "lotes": set(),
        }
    )

    for mov in movimentacoes:
        local = _para_local(mov.data)
        if local.date() < corte:
            continue
        chave = (local.year, local.month)
        linha = acumulado[chave]
        linha["valor_custo"] += mov.valor_custo
        linha["valor_venda"] += mov.valor_venda
        linha["quantidade"] += mov.quantidade
        linha["lotes"].add(mov.lote_id)

    return [
        PerdaMensal(
            ano=ano,
            mes=mes,
            valor_custo=dados["valor_custo"].quantize(_CENTAVO),
            valor_venda=dados["valor_venda"].quantize(_CENTAVO),
            quantidade=dados["quantidade"],
            lotes=len(dados["lotes"]),
        )
        for (ano, mes), dados in sorted(acumulado.items())
    ]


def _para_local(momento: datetime) -> datetime:
    return momento.astimezone(config.FUSO_LOJA)


def _inicio_do_mes(referencia: date, meses_atras: int) -> date:
    ano, mes = referencia.year, referencia.month - meses_atras
    while mes <= 0:
        mes += 12
        ano -= 1
    return date(ano, mes, 1)
