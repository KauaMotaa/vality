from __future__ import annotations

from datetime import date, timedelta
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session, joinedload

import config
from models import Lote, Produto
from schemas import LoteComProduto, ProdutoEmRuptura


def lotes_vencendo(
    db: Session,
    dias: int | None = None,
    dias_vencido_max: int | None = None,
) -> list[Lote]:
    """Lotes com saldo que vencem dentro de `dias` dias.

    Inclui os já vencidos, mas **só até `dias_vencido_max` dias atrás**.
    Esse limite inferior não existia, e o efeito era visível: um lote
    vencido em 1990 que ficou com saldo por erro de cadastro aparecia na
    tela de alertas todos os dias, pra sempre, empurrando pra baixo o que
    realmente dava pra salvar. Depois do prazo ele sai do alerta e
    continua no estoque e no painel — o problema dele é de cadastro, não
    de validade.

    O produto vem no mesmo SELECT (`joinedload`) porque todo mundo que
    chama isso precisa do nome dele em seguida. Antes o app fazia uma
    segunda chamada a `/produtos` e casava os dois no celular, em toda
    troca de aba.
    """
    dias = config.dias_alerta() if dias is None else dias
    if dias_vencido_max is None:
        dias_vencido_max = config.dias_vencido_max()

    hoje = date.today()
    limite_superior = hoje + timedelta(days=dias)
    limite_inferior = hoje - timedelta(days=dias_vencido_max)

    stmt = (
        select(Lote)
        .options(joinedload(Lote.produto))
        .where(Lote.ativo.is_(True))
        .where(Lote.quantidade_atual > 0)
        .where(Lote.data_validade <= limite_superior)
        .where(Lote.data_validade >= limite_inferior)
        .order_by(Lote.data_validade.asc(), Lote.id.asc())
    )
    return list(db.scalars(stmt).unique())


def para_leitura(lote: Lote, hoje: date | None = None) -> LoteComProduto:
    """Monta o payload que o app consome, com nome e dias já calculados."""
    hoje = hoje or date.today()
    return LoteComProduto(
        id=lote.id,
        produto_id=lote.produto_id,
        quantidade_atual=lote.quantidade_atual,
        data_validade=lote.data_validade,
        data_entrada=lote.data_entrada,
        fornecedor=lote.fornecedor,
        preco_custo=lote.preco_custo,
        preco_venda=lote.preco_venda,
        ativo=lote.ativo,
        criado_em=lote.criado_em,
        produto_nome=lote.produto.nome,
        produto_unidade=lote.produto.unidade_medida,
        dias_para_vencer=(lote.data_validade - hoje).days,
    )


def produtos_em_ruptura(db: Session) -> list[ProdutoEmRuptura]:
    """Produtos cujo saldo caiu abaixo do mínimo.

    O campo `estoque_minimo` existia no modelo desde o começo e nunca
    era lido por ninguém — nem pelo backend, nem pelo app. Agora ele
    serve pra alguma coisa: produto que acabou é venda perdida, do mesmo
    jeito que produto vencido é dinheiro no lixo.
    """
    saldo = (
        select(
            Lote.produto_id.label("produto_id"),
            func.coalesce(func.sum(Lote.quantidade_atual), 0).label("saldo"),
        )
        .where(Lote.ativo.is_(True))
        .group_by(Lote.produto_id)
        .subquery()
    )

    stmt = (
        select(Produto, func.coalesce(saldo.c.saldo, 0))
        .outerjoin(saldo, saldo.c.produto_id == Produto.id)
        .where(Produto.ativo.is_(True))
        .where(Produto.estoque_minimo > 0)
        .order_by(Produto.nome)
    )

    resultado: list[ProdutoEmRuptura] = []
    for produto, saldo_atual in db.execute(stmt):
        atual = Decimal(str(saldo_atual or 0))
        if atual < produto.estoque_minimo:
            resultado.append(
                ProdutoEmRuptura(
                    produto_id=produto.id,
                    produto_nome=produto.nome,
                    unidade_medida=produto.unidade_medida,
                    estoque_atual=atual,
                    estoque_minimo=produto.estoque_minimo,
                )
            )
    return resultado
