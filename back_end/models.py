from __future__ import annotations

import enum
from datetime import date, datetime, timezone
from decimal import Decimal

from sqlalchemy import DateTime, ForeignKey, Numeric, String, TypeDecorator
from sqlalchemy import Enum as SAEnum
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship


class Base(DeclarativeBase):
    pass


# ------------------------------------------------------------- horário ----

class UTCDateTime(TypeDecorator):
    """Grava sempre em UTC e devolve sempre *com* fuso.

    O SQLite não guarda offset nenhum: se você salvar um `datetime`
    ingênuo, ele volta ingênuo e ninguém sabe em que fuso aquilo estava.
    Era o bug antigo — `datetime.utcnow()` gravava UTC, o resto do
    sistema lia como se fosse horário de Brasília, e toda movimentação
    feita depois das 21h caía no dia seguinte em qualquer relatório.

    Aqui a conversão é obrigatória nas duas pontas, então é impossível
    um horário ingênuo entrar no banco por descuido.
    """

    impl = DateTime
    cache_ok = True

    def process_bind_param(self, value, dialect):
        if value is None:
            return None
        if value.tzinfo is None:
            raise ValueError(
                "datetime sem fuso chegando no banco — use agora_utc()"
            )
        return value.astimezone(timezone.utc).replace(tzinfo=None)

    def process_result_value(self, value, dialect):
        if value is None:
            return None
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


def agora_utc() -> datetime:
    """O único jeito certo de pegar "agora" neste projeto."""
    return datetime.now(timezone.utc)


# --------------------------------------------------------------- enums ----

class UnidadeMedida(str, enum.Enum):
    UNIDADE = "un"
    QUILO = "kg"
    LITRO = "l"
    CAIXA = "cx"


class TipoMovimentacao(str, enum.Enum):
    ENTRADA = "entrada"
    SAIDA_VENDA = "saida_venda"
    SAIDA_PERDA = "saida_perda"
    AJUSTE = "ajuste"


class OrigemMovimentacao(str, enum.Enum):
    MANUAL = "manual"
    SCANNER = "scanner"
    NFE = "nfe"
    # futuro: STONE_API, DATAPRO_API — mesmo adapter (FonteDeSaida),
    # só troca a implementação. Ver services/fonte_venda.py


#: Quantidades são decimais (3 casas) porque mercado de bairro vende a
#: granel: 1,5 kg de queijo, 0,75 l de azeite. Com `int` não havia como
#: registrar isso, e a pessoa era obrigada a arredondar — o que fazia o
#: painel financeiro divergir da prateleira.
Quantidade = Numeric(12, 3, asdecimal=True)
Dinheiro = Numeric(10, 2, asdecimal=True)


# ------------------------------------------------------------- produto ----

class Produto(Base):
    __tablename__ = "produtos"

    id: Mapped[int] = mapped_column(primary_key=True)
    nome: Mapped[str] = mapped_column(String(120))
    codigo_barras: Mapped[str | None] = mapped_column(String(64), unique=True, index=True)
    categoria: Mapped[str | None] = mapped_column(String(60))
    unidade_medida: Mapped[UnidadeMedida] = mapped_column(
        SAEnum(UnidadeMedida), default=UnidadeMedida.UNIDADE
    )
    estoque_minimo: Mapped[Decimal] = mapped_column(Quantidade, default=Decimal("0"))

    #: Soft delete. Produto nunca é apagado de verdade: apagar levava as
    #: movimentações junto pelo cascade, ou seja, destruía exatamente o
    #: histórico que o painel usa pra dizer quanto já se perdeu.
    ativo: Mapped[bool] = mapped_column(default=True, index=True)
    excluido_em: Mapped[datetime | None] = mapped_column(UTCDateTime)

    criado_em: Mapped[datetime] = mapped_column(UTCDateTime, default=agora_utc)
    atualizado_em: Mapped[datetime] = mapped_column(
        UTCDateTime, default=agora_utc, onupdate=agora_utc
    )

    # Sem `delete-orphan`: o histórico tem que sobreviver ao produto.
    lotes: Mapped[list["Lote"]] = relationship(back_populates="produto")


# ---------------------------------------------------------------- lote ----

class Lote(Base):
    """Cada entrada de mercadoria vira um lote — é o lote que carrega a
    validade, não o produto. Um mesmo produto pode ter vários lotes com
    datas de validade diferentes ao mesmo tempo (compra nova chegou antes
    da antiga acabar)."""

    __tablename__ = "lotes"

    id: Mapped[int] = mapped_column(primary_key=True)
    produto_id: Mapped[int] = mapped_column(ForeignKey("produtos.id"), index=True)
    quantidade_atual: Mapped[Decimal] = mapped_column(Quantidade, default=Decimal("0"))
    data_entrada: Mapped[date] = mapped_column(default=date.today)
    data_validade: Mapped[date] = mapped_column(index=True)
    fornecedor: Mapped[str | None] = mapped_column(String(120))
    preco_custo: Mapped[Decimal | None] = mapped_column(Dinheiro)

    #: Preço de venda **congelado na entrada**, igual ao custo. É o que
    #: permite dizer "deixei de ganhar R$ X", que é o número que o dono
    #: da loja realmente quer ver — o custo perdido é sempre menor e
    #: subestima o tamanho do problema.
    preco_venda: Mapped[Decimal | None] = mapped_column(Dinheiro)

    ativo: Mapped[bool] = mapped_column(default=True, index=True)
    excluido_em: Mapped[datetime | None] = mapped_column(UTCDateTime)

    criado_em: Mapped[datetime] = mapped_column(UTCDateTime, default=agora_utc)
    atualizado_em: Mapped[datetime] = mapped_column(
        UTCDateTime, default=agora_utc, onupdate=agora_utc
    )

    produto: Mapped["Produto"] = relationship(back_populates="lotes")
    movimentacoes: Mapped[list["MovimentacaoEstoque"]] = relationship(
        back_populates="lote"
    )

    @property
    def valor_custo(self) -> Decimal:
        if self.preco_custo is None:
            return Decimal("0")
        return (self.quantidade_atual * self.preco_custo).quantize(Decimal("0.01"))

    @property
    def valor_venda(self) -> Decimal:
        if self.preco_venda is None:
            return Decimal("0")
        return (self.quantidade_atual * self.preco_venda).quantize(Decimal("0.01"))


# -------------------------------------------------------- movimentação ----

class MovimentacaoEstoque(Base):
    """Histórico imutável — nunca é editado, só inserido.

    `quantidade_atual` do lote é a soma corrente; a movimentação é o log
    de auditoria de como ela chegou lá. Guardamos o custo e o preço de
    venda do momento da baixa porque o lote pode ser corrigido depois, e
    um relatório de perda do mês passado não pode mudar de valor por
    causa disso.
    """

    __tablename__ = "movimentacoes_estoque"

    id: Mapped[int] = mapped_column(primary_key=True)
    lote_id: Mapped[int] = mapped_column(ForeignKey("lotes.id"), index=True)
    tipo: Mapped[TipoMovimentacao] = mapped_column(SAEnum(TipoMovimentacao), index=True)
    origem: Mapped[OrigemMovimentacao] = mapped_column(SAEnum(OrigemMovimentacao))
    quantidade: Mapped[Decimal] = mapped_column(Quantidade)
    data: Mapped[datetime] = mapped_column(UTCDateTime, default=agora_utc, index=True)
    observacao: Mapped[str | None] = mapped_column(String(255))

    #: Quem fez. Um log de auditoria sem autor não audita nada — e são
    #: duas pessoas usando o sistema no mesmo balcão.
    autor: Mapped[str | None] = mapped_column(String(60))

    custo_unitario: Mapped[Decimal | None] = mapped_column(Dinheiro)
    venda_unitaria: Mapped[Decimal | None] = mapped_column(Dinheiro)

    lote: Mapped["Lote"] = relationship(back_populates="movimentacoes")

    @property
    def valor_custo(self) -> Decimal:
        if self.custo_unitario is None:
            return Decimal("0")
        return (self.quantidade * self.custo_unitario).quantize(Decimal("0.01"))

    @property
    def valor_venda(self) -> Decimal:
        if self.venda_unitaria is None:
            return Decimal("0")
        return (self.quantidade * self.venda_unitaria).quantize(Decimal("0.01"))


# ---------------------------------------------------- nota de entrada ----

class NotaEntrada(Base):
    """Rascunho de entrada vindo do XML da NF-e.

    Por que isso existe: digitar nota de entrada item por item é a parte
    que faz o sistema ser abandonado. O XML da NF-e já traz produto,
    código de barras, quantidade e custo — e a loja recebe esse arquivo
    de todo fornecedor por obrigação legal, sem depender de API nem de
    parceria com ninguém.

    O fluxo é de dois passos de propósito: importar só monta o rascunho,
    sem tocar no estoque. A pessoa então confirma preenchendo apenas a
    validade de cada item, que é o único dado que a nota não tem.
    """

    __tablename__ = "notas_entrada"

    id: Mapped[int] = mapped_column(primary_key=True)
    chave: Mapped[str | None] = mapped_column(String(60), unique=True, index=True)
    numero: Mapped[str | None] = mapped_column(String(20))
    serie: Mapped[str | None] = mapped_column(String(10))
    fornecedor: Mapped[str | None] = mapped_column(String(160))
    fornecedor_cnpj: Mapped[str | None] = mapped_column(String(20))
    data_emissao: Mapped[date | None] = mapped_column()
    valor_total: Mapped[Decimal | None] = mapped_column(Dinheiro)

    importada_em: Mapped[datetime] = mapped_column(UTCDateTime, default=agora_utc)
    confirmada_em: Mapped[datetime | None] = mapped_column(UTCDateTime)

    itens: Mapped[list["ItemNotaEntrada"]] = relationship(
        back_populates="nota", cascade="all, delete-orphan"
    )

    @property
    def confirmada(self) -> bool:
        return self.confirmada_em is not None


class ItemNotaEntrada(Base):
    """Um item do XML, já casado com o catálogo quando o EAN bate."""

    __tablename__ = "itens_nota_entrada"

    id: Mapped[int] = mapped_column(primary_key=True)
    nota_id: Mapped[int] = mapped_column(ForeignKey("notas_entrada.id"), index=True)

    descricao: Mapped[str] = mapped_column(String(160))
    codigo_barras: Mapped[str | None] = mapped_column(String(64), index=True)
    codigo_fornecedor: Mapped[str | None] = mapped_column(String(64))
    unidade: Mapped[str | None] = mapped_column(String(10))
    quantidade: Mapped[Decimal] = mapped_column(Quantidade)
    valor_unitario: Mapped[Decimal | None] = mapped_column(Dinheiro)

    #: Preenchido na importação quando o EAN já existe no catálogo.
    #: `None` significa "produto novo, vai ser cadastrado na confirmação".
    produto_id: Mapped[int | None] = mapped_column(ForeignKey("produtos.id"))

    #: O único dado que a nota não tem — a pessoa preenche na confirmação.
    data_validade: Mapped[date | None] = mapped_column()
    preco_venda: Mapped[Decimal | None] = mapped_column(Dinheiro)

    #: Item que a pessoa decidiu não lançar (brinde, item que não controla
    #: validade, divergência com o que chegou na caixa).
    ignorado: Mapped[bool] = mapped_column(default=False)

    lote_id: Mapped[int | None] = mapped_column(ForeignKey("lotes.id"))

    nota: Mapped["NotaEntrada"] = relationship(back_populates="itens")
    produto: Mapped["Produto | None"] = relationship()
