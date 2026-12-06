"""Validação de entrada e saída da API.

A regra que guia este arquivo: **o banco não deve ser capaz de receber
um número impossível.** Antes, `quantidade` era um `int` solto, e isso
abria três furos reais:

* `POST /lotes/{id}/saida` com `quantidade: -5` passava pela checagem
  `estoque < quantidade` (porque `0 < -5` é falso) e **aumentava** o
  estoque em 5 — uma saída que vira entrada.
* `quantidade: 0` gravava movimentação fantasma no histórico.
* `quantidade_atual: -20` criava lote com estoque negativo.

Agora todos os limites são declarados no schema, então a API responde
422 antes de qualquer coisa chegar perto do banco.
"""

from __future__ import annotations

from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Annotated

from pydantic import BaseModel, ConfigDict, Field, field_validator

from models import OrigemMovimentacao, TipoMovimentacao, UnidadeMedida

# Quantidade sempre positiva, até 3 casas (granel: 1,5 kg / 0,75 l).
QuantidadePositiva = Annotated[
    Decimal, Field(gt=0, max_digits=12, decimal_places=3)
]
QuantidadeNaoNegativa = Annotated[
    Decimal, Field(ge=0, max_digits=12, decimal_places=3)
]
DinheiroNaoNegativo = Annotated[
    Decimal, Field(ge=0, max_digits=10, decimal_places=2)
]

#: Fora dessa faixa é erro de digitação, não validade. O caso real é
#: trocar o ano: digitar 2206 em vez de 2026 criava um lote que nunca
#: vencia e nunca mais aparecia em alerta nenhum.
_VALIDADE_MINIMA = date(2000, 1, 1)
_VALIDADE_MAXIMA_ANOS = 15


def _checar_validade(v: date) -> date:
    if v < _VALIDADE_MINIMA:
        raise ValueError(
            f"data de validade anterior a {_VALIDADE_MINIMA:%d/%m/%Y} — "
            "confira o ano digitado"
        )
    limite = date.today() + timedelta(days=365 * _VALIDADE_MAXIMA_ANOS)
    if v > limite:
        raise ValueError(
            f"data de validade acima de {_VALIDADE_MAXIMA_ANOS} anos no "
            "futuro — confira o ano digitado"
        )
    return v


# ------------------------------------------------------------- produto ----

class ProdutoBase(BaseModel):
    nome: str = Field(min_length=1, max_length=120)
    codigo_barras: str | None = Field(default=None, max_length=64)
    categoria: str | None = Field(default=None, max_length=60)
    unidade_medida: UnidadeMedida = UnidadeMedida.UNIDADE
    estoque_minimo: QuantidadeNaoNegativa = Decimal("0")

    @field_validator("nome")
    @classmethod
    def _nome_sem_espaco_sobrando(cls, v: str) -> str:
        limpo = v.strip()
        if not limpo:
            raise ValueError("nome não pode ser só espaço")
        return limpo

    @field_validator("codigo_barras")
    @classmethod
    def _codigo_vazio_e_nulo(cls, v: str | None) -> str | None:
        """String vazia e `None` significam a mesma coisa aqui: "sem
        código". Deixar as duas formas conviverem fazia o índice único
        rejeitar o segundo produto sem código de barras."""
        if v is None:
            return None
        limpo = v.strip()
        return limpo or None


class ProdutoCreate(ProdutoBase):
    pass


class ProdutoUpdate(BaseModel):
    """PATCH: só o que vem no corpo é alterado.

    Isso não existia. Digitou o nome errado? A única saída era excluir o
    produto — e excluir levava o histórico junto.
    """

    nome: str | None = Field(default=None, min_length=1, max_length=120)
    codigo_barras: str | None = Field(default=None, max_length=64)
    categoria: str | None = Field(default=None, max_length=60)
    unidade_medida: UnidadeMedida | None = None
    estoque_minimo: QuantidadeNaoNegativa | None = None


class ProdutoRead(ProdutoBase):
    model_config = ConfigDict(from_attributes=True)

    id: int
    ativo: bool
    criado_em: datetime


# ---------------------------------------------------------------- lote ----

class LoteBase(BaseModel):
    quantidade_atual: QuantidadePositiva
    data_validade: date
    data_entrada: date | None = None
    fornecedor: str | None = Field(default=None, max_length=120)
    preco_custo: DinheiroNaoNegativo | None = None
    preco_venda: DinheiroNaoNegativo | None = None

    _v = field_validator("data_validade")(_checar_validade)


class LoteCreate(LoteBase):
    pass


class LoteUpdate(BaseModel):
    """PATCH de lote — corrigir validade digitada errada é a operação
    mais comum do dia a dia, e era justamente a que não existia.

    `quantidade_atual` **não** está aqui de propósito: mexer no saldo
    sem gerar movimentação quebraria a reconciliação entre o histórico e
    o estoque. Pra isso existe `POST /lotes/{id}/ajuste`.
    """

    data_validade: date | None = None
    data_entrada: date | None = None
    fornecedor: str | None = Field(default=None, max_length=120)
    preco_custo: DinheiroNaoNegativo | None = None
    preco_venda: DinheiroNaoNegativo | None = None

    @field_validator("data_validade")
    @classmethod
    def _validade(cls, v: date | None) -> date | None:
        return None if v is None else _checar_validade(v)


class LoteRead(LoteBase):
    model_config = ConfigDict(from_attributes=True)

    #: Na **leitura** a quantidade pode ser 0 — é o estado normal de um
    #: lote que teve baixa total, e a tela de detalhe do produto lista
    #: esses lotes de propósito. Herdar o `gt=0` de `LoteBase`, que vale
    #: pra entrada (criar lote com 0 não faz sentido), fazia a API
    #: devolver 500 ao ler qualquer lote zerado.
    quantidade_atual: QuantidadeNaoNegativa

    id: int
    produto_id: int
    ativo: bool
    criado_em: datetime


class LoteComProduto(LoteRead):
    """Lote já com o nome do produto embutido.

    O app fazia duas chamadas (`/alertas/vencendo` + `/produtos`) e
    casava os dois no cliente só pra escrever o nome na tela. Isso
    acontecia em toda troca de aba, e no agendamento de notificação
    também — duas viagens de rede onde uma resolve.
    """

    produto_nome: str
    produto_unidade: UnidadeMedida
    dias_para_vencer: int


# ------------------------------------------------------- movimentação ----

class MovimentacaoRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    lote_id: int
    tipo: TipoMovimentacao
    origem: OrigemMovimentacao
    quantidade: Decimal
    data: datetime
    observacao: str | None = None
    autor: str | None = None
    custo_unitario: Decimal | None = None
    venda_unitaria: Decimal | None = None


class SaidaRequest(BaseModel):
    """Baixa em um lote específico.

    `quantidade` é obrigatória e precisa ser > 0. O app mandava sempre o
    saldo inteiro do lote, o que impedia registrar "vendi 3 dos 12" — e
    aí o saldo no sistema descolava da prateleira.
    """

    quantidade: QuantidadePositiva
    origem: OrigemMovimentacao = OrigemMovimentacao.MANUAL
    tipo: TipoMovimentacao = TipoMovimentacao.SAIDA_VENDA
    observacao: str | None = Field(default=None, max_length=255)
    autor: str | None = Field(default=None, max_length=60)

    @field_validator("tipo")
    @classmethod
    def _so_saida(cls, v: TipoMovimentacao) -> TipoMovimentacao:
        if v not in (TipoMovimentacao.SAIDA_VENDA, TipoMovimentacao.SAIDA_PERDA):
            raise ValueError(
                "tipo de saída deve ser saida_venda ou saida_perda "
                "(para correção de saldo use /lotes/{id}/ajuste)"
            )
        return v


class SaidaProdutoRequest(BaseModel):
    """Baixa por produto, consumindo os lotes em FEFO.

    FEFO = *first expired, first out*: sai primeiro o que vence antes.
    É o que a pessoa faz na prateleira sem pensar, e era o que o sistema
    não sabia fazer — obrigava escolher o lote na mão, item por item.
    """

    quantidade: QuantidadePositiva
    origem: OrigemMovimentacao = OrigemMovimentacao.MANUAL
    tipo: TipoMovimentacao = TipoMovimentacao.SAIDA_VENDA
    observacao: str | None = Field(default=None, max_length=255)
    autor: str | None = Field(default=None, max_length=60)


class AjusteRequest(BaseModel):
    """Correção de saldo por contagem de inventário.

    Separado da saída porque a intenção é outra: aqui a pessoa está
    dizendo "contei e tem 7", não "vendi 5". O sistema calcula a
    diferença e grava um AJUSTE, pra o histórico não virar uma venda que
    nunca houve.
    """

    quantidade_contada: QuantidadeNaoNegativa
    observacao: str | None = Field(default=None, max_length=255)
    autor: str | None = Field(default=None, max_length=60)


# --------------------------------------------------------- relatórios ----

class ResumoPainel(BaseModel):
    """Os números do painel, calculados no servidor.

    Antes o app baixava todos os lotes e somava no celular. Além de
    gastar rede, o cálculo de "em risco" ficava duplicado em dois
    lugares (painel e tela de alertas) e os dois já tinham divergido uma
    vez na janela de dias.
    """

    valor_em_risco: Decimal
    valor_vencido: Decimal
    valor_em_estoque: Decimal
    venda_em_risco: Decimal
    venda_vencida: Decimal
    margem_em_risco: Decimal
    qtd_lotes_em_risco: int
    qtd_lotes_vencidos: int
    lotes_sem_custo: int
    lotes_sem_preco_venda: int
    janela_dias: int


class PerdaMensal(BaseModel):
    """Uma linha do histórico de perdas."""

    ano: int
    mes: int
    valor_custo: Decimal
    valor_venda: Decimal
    quantidade: Decimal
    lotes: int


class ProdutoEmRuptura(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    produto_id: int
    produto_nome: str
    unidade_medida: UnidadeMedida
    estoque_atual: Decimal
    estoque_minimo: Decimal


# -------------------------------------------------------------- NF-e ----

class ItemNotaRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    descricao: str
    codigo_barras: str | None
    codigo_fornecedor: str | None
    unidade: str | None
    quantidade: Decimal
    valor_unitario: Decimal | None
    produto_id: int | None
    produto_nome: str | None = None
    data_validade: date | None
    preco_venda: Decimal | None
    ignorado: bool
    lote_id: int | None


class NotaEntradaRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    chave: str | None
    numero: str | None
    serie: str | None
    fornecedor: str | None
    fornecedor_cnpj: str | None
    data_emissao: date | None
    valor_total: Decimal | None
    importada_em: datetime
    confirmada_em: datetime | None
    itens: list[ItemNotaRead]


class ItemNotaUpdate(BaseModel):
    """O que a pessoa preenche na conferência da nota."""

    data_validade: date | None = None
    preco_venda: DinheiroNaoNegativo | None = None
    ignorado: bool | None = None
    produto_id: int | None = None

    @field_validator("data_validade")
    @classmethod
    def _validade(cls, v: date | None) -> date | None:
        return None if v is None else _checar_validade(v)


class ConfirmacaoNotaResultado(BaseModel):
    nota_id: int
    lotes_criados: int
    produtos_criados: int
    itens_ignorados: int
    itens_sem_validade: int
