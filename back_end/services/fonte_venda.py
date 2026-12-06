from __future__ import annotations

from abc import ABC, abstractmethod
from decimal import Decimal

from sqlalchemy import update
from sqlalchemy.orm import Session

from models import (
    Lote,
    MovimentacaoEstoque,
    OrigemMovimentacao,
    Produto,
    TipoMovimentacao,
)


class EstoqueInsuficiente(ValueError):
    """Pediu baixa de mais do que existe no lote/produto."""


class ConflitoDeConcorrencia(ValueError):
    """Duas baixas no mesmo lote ao mesmo tempo."""


class FonteDeSaida(ABC):
    """Interface pra qualquer jeito de dar baixa no estoque de um lote.

    Hoje: SaidaManual (formulário no sistema) e SaidaScanner (app Flutter
    lendo código de barras). Amanhã, se você conseguir acesso à API da
    Stone (Connect 2.0) ou da DataPro: cria um SaidaStoneAPI(FonteDeSaida)
    implementando o mesmo contrato, e o resto do sistema nem percebe a
    diferença — endpoints, testes e queries de alerta continuam iguais.
    """

    origem: OrigemMovimentacao

    @abstractmethod
    def registrar_saida(
        self,
        db: Session,
        lote_id: int,
        quantidade: Decimal,
        tipo: TipoMovimentacao = TipoMovimentacao.SAIDA_VENDA,
        observacao: str | None = None,
        autor: str | None = None,
    ) -> MovimentacaoEstoque:
        ...

    # ------------------------------------------------------------------
    def _aplicar(
        self,
        db: Session,
        lote_id: int,
        quantidade: Decimal,
        tipo: TipoMovimentacao,
        observacao: str | None = None,
        autor: str | None = None,
    ) -> MovimentacaoEstoque:
        lote = db.get(Lote, lote_id)
        if lote is None or not lote.ativo:
            raise ValueError(f"Lote {lote_id} não encontrado")

        saldo = lote.quantidade_atual
        if saldo < quantidade:
            raise EstoqueInsuficiente(
                f"Lote tem {_fmt(saldo)} e a baixa pedida é de {_fmt(quantidade)}"
            )

        # Baixa condicionada ao saldo que acabamos de ler. Se outra pessoa
        # deu baixa no mesmo lote entre o SELECT e o UPDATE, o WHERE não
        # casa, `rowcount` vem 0 e a operação é recusada em vez de
        # sobrescrever silenciosamente o saldo do outro. São duas
        # funcionárias no mesmo balcão com dois celulares: isso acontece.
        resultado = db.execute(
            update(Lote)
            .where(Lote.id == lote_id, Lote.quantidade_atual == saldo)
            .values(quantidade_atual=saldo - quantidade)
        )
        if resultado.rowcount != 1:
            db.rollback()
            raise ConflitoDeConcorrencia(
                "O saldo deste lote mudou agora mesmo. Recarregue a lista e "
                "tente de novo."
            )

        mov = MovimentacaoEstoque(
            lote_id=lote_id,
            tipo=tipo,
            origem=self.origem,
            quantidade=quantidade,
            observacao=observacao,
            autor=autor,
            # Congelados no momento da baixa: corrigir o preço do lote
            # depois não pode mudar o valor de um relatório já fechado.
            custo_unitario=lote.preco_custo,
            venda_unitaria=lote.preco_venda,
        )
        db.add(mov)
        db.commit()
        db.refresh(mov)
        db.refresh(lote)
        return mov


class SaidaManual(FonteDeSaida):
    origem = OrigemMovimentacao.MANUAL

    def registrar_saida(
        self, db, lote_id, quantidade,
        tipo=TipoMovimentacao.SAIDA_VENDA, observacao=None, autor=None,
    ):
        return self._aplicar(db, lote_id, quantidade, tipo, observacao, autor)


class SaidaScanner(FonteDeSaida):
    origem = OrigemMovimentacao.SCANNER

    def registrar_saida(
        self, db, lote_id, quantidade,
        tipo=TipoMovimentacao.SAIDA_VENDA, observacao=None, autor=None,
    ):
        return self._aplicar(db, lote_id, quantidade, tipo, observacao, autor)


FONTES: dict[OrigemMovimentacao, FonteDeSaida] = {
    OrigemMovimentacao.MANUAL: SaidaManual(),
    OrigemMovimentacao.SCANNER: SaidaScanner(),
}


# --------------------------------------------------------------- FEFO ----

def lotes_fefo(db: Session, produto_id: int) -> list[Lote]:
    """Lotes com saldo, do que vence primeiro pro que vence depois."""
    return list(
        db.query(Lote)
        .filter(
            Lote.produto_id == produto_id,
            Lote.ativo.is_(True),
            Lote.quantidade_atual > 0,
        )
        .order_by(Lote.data_validade.asc(), Lote.id.asc())
        .all()
    )


def registrar_saida_fefo(
    db: Session,
    produto_id: int,
    quantidade: Decimal,
    tipo: TipoMovimentacao = TipoMovimentacao.SAIDA_VENDA,
    origem: OrigemMovimentacao = OrigemMovimentacao.MANUAL,
    observacao: str | None = None,
    autor: str | None = None,
) -> list[MovimentacaoEstoque]:
    """Dá baixa no produto consumindo os lotes que vencem antes.

    É o que a pessoa faz na prateleira sem pensar duas vezes. O sistema
    obrigava escolher o lote na mão: com três lotes do mesmo iogurte na
    gôndola, era ela quem tinha que lembrar qual vencia primeiro.

    Checa o total **antes** de mexer em qualquer lote, pra não deixar uma
    baixa pela metade quando a quantidade pedida passa do estoque.
    """
    produto = db.get(Produto, produto_id)
    if produto is None or not produto.ativo:
        raise ValueError(f"Produto {produto_id} não encontrado")

    lotes = lotes_fefo(db, produto_id)
    disponivel = sum((l.quantidade_atual for l in lotes), Decimal("0"))
    if disponivel < quantidade:
        raise EstoqueInsuficiente(
            f"{produto.nome} tem {_fmt(disponivel)} em estoque e a baixa "
            f"pedida é de {_fmt(quantidade)}"
        )

    fonte = FONTES[origem]
    restante = quantidade
    movimentacoes: list[MovimentacaoEstoque] = []

    for lote in lotes:
        if restante <= 0:
            break
        usar = min(lote.quantidade_atual, restante)
        movimentacoes.append(
            fonte.registrar_saida(db, lote.id, usar, tipo, observacao, autor)
        )
        restante -= usar

    return movimentacoes


# -------------------------------------------------------------- ajuste ----

def registrar_ajuste(
    db: Session,
    lote_id: int,
    quantidade_contada: Decimal,
    observacao: str | None = None,
    autor: str | None = None,
) -> MovimentacaoEstoque | None:
    """Corrige o saldo por contagem física, gravando a diferença.

    Separado da saída porque a intenção é outra: "contei e tem 7" não é
    "vendi 5". Gravar contagem como venda inventaria faturamento que não
    existiu e contamina o relatório de perdas.

    Devolve `None` quando a contagem confere com o sistema — nesse caso
    não há o que registrar.
    """
    lote = db.get(Lote, lote_id)
    if lote is None or not lote.ativo:
        raise ValueError(f"Lote {lote_id} não encontrado")

    diferenca = quantidade_contada - lote.quantidade_atual
    if diferenca == 0:
        return None

    lote.quantidade_atual = quantidade_contada
    mov = MovimentacaoEstoque(
        lote_id=lote_id,
        tipo=TipoMovimentacao.AJUSTE,
        origem=OrigemMovimentacao.MANUAL,
        # Guardamos o módulo da diferença e explicamos o sinal na
        # observação, pra somatória de quantidade nunca ficar negativa.
        quantidade=abs(diferenca),
        observacao=_texto_ajuste(diferenca, observacao),
        autor=autor,
        custo_unitario=lote.preco_custo,
        venda_unitaria=lote.preco_venda,
    )
    db.add(mov)
    db.commit()
    db.refresh(mov)
    return mov


def _texto_ajuste(diferenca: Decimal, observacao: str | None) -> str:
    sinal = "sobra" if diferenca > 0 else "falta"
    base = f"Inventário: {sinal} de {_fmt(abs(diferenca))}"
    return f"{base} — {observacao}" if observacao else base


def _fmt(v: Decimal) -> str:
    """Mostra 3 como "3" e 1.5 como "1,5" — sem zeros à direita."""
    texto = format(v.normalize(), "f")
    return texto.replace(".", ",")
