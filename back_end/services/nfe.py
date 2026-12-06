"""Importador do XML da NF-e de entrada.

**Por que isso é a peça mais valiosa do sistema.** O alerta de validade
resolve uma dor que o dono da loja tolera há anos. Digitar nota de
entrada item por item é uma dor que ele sente toda semana, com
cronômetro: são horas de alguém bipando e teclando. E o XML da NF-e já
traz produto, código de barras, quantidade e custo — a loja recebe esse
arquivo de todo fornecedor por obrigação legal, sem depender de API
pública, de parceria comercial ou da boa vontade do fornecedor do PDV.

O fluxo tem dois passos de propósito:

1. `importar_xml` lê o arquivo e monta um **rascunho**. Não toca no
   estoque. Se a nota já foi importada antes (mesma chave), recusa.
2. A pessoa confere o rascunho preenchendo só a **validade** de cada
   item — o único dado que a nota não tem. Depois `confirmar_nota`
   transforma os itens em lotes de verdade.

Separar os dois passos é o que permite importar a nota no PC (onde o
XML chega por e-mail) e conferir as validades no celular, na frente da
caixa, onde as datas estão impressas.

Segurança: o XML vem de fora, então o parse é feito com `defusedxml`.
`xml.etree` puro aceita entidades que explodem em memória — uma nota de
2 KB derruba o servidor da loja.
"""

from __future__ import annotations

import logging
import re
from datetime import date, datetime
from decimal import Decimal, InvalidOperation

from defusedxml import ElementTree as SafeET
from sqlalchemy import select
from sqlalchemy.orm import Session

from models import (
    ItemNotaEntrada,
    Lote,
    MovimentacaoEstoque,
    NotaEntrada,
    OrigemMovimentacao,
    Produto,
    TipoMovimentacao,
    UnidadeMedida,
    agora_utc,
)

logger = logging.getLogger(__name__)

NS = {"n": "http://www.portalfiscal.inf.br/nfe"}

#: Nota fiscal de verdade tem alguns KB. Acima disso não é nota.
TAMANHO_MAXIMO_XML = 4 * 1024 * 1024

#: O que a SEFAZ escreve em `cEAN` quando o produto não tem GTIN.
_SEM_GTIN = {"", "SEM GTIN", "SEM_GTIN", "0"}

#: `uCom` do fornecedor → unidade do nosso cadastro. O mapa é
#: deliberadamente conservador: o que não estiver aqui entra como
#: UNIDADE e a pessoa corrige. Chutar unidade errada é pior que não
#: chutar, porque bagunça o estoque sem avisar.
_UNIDADES = {
    "UN": UnidadeMedida.UNIDADE, "UND": UnidadeMedida.UNIDADE,
    "UNID": UnidadeMedida.UNIDADE, "PC": UnidadeMedida.UNIDADE,
    "PÇ": UnidadeMedida.UNIDADE, "PEC": UnidadeMedida.UNIDADE,
    "KG": UnidadeMedida.QUILO, "KGS": UnidadeMedida.QUILO,
    "L": UnidadeMedida.LITRO, "LT": UnidadeMedida.LITRO,
    "LTR": UnidadeMedida.LITRO, "LITRO": UnidadeMedida.LITRO,
    "CX": UnidadeMedida.CAIXA, "CAIXA": UnidadeMedida.CAIXA,
    "FD": UnidadeMedida.CAIXA, "DP": UnidadeMedida.CAIXA,
}


class NotaInvalida(ValueError):
    """O arquivo não é uma NF-e que a gente saiba ler."""


class NotaJaImportada(ValueError):
    """Mesma chave de acesso já está no banco."""


# ------------------------------------------------------------- parsing ----

def _texto(no, caminho: str) -> str | None:
    if no is None:
        return None
    achado = no.find(caminho, NS)
    if achado is None or achado.text is None:
        return None
    limpo = achado.text.strip()
    return limpo or None


def _decimal(no, caminho: str) -> Decimal | None:
    bruto = _texto(no, caminho)
    if bruto is None:
        return None
    try:
        return Decimal(bruto.replace(",", "."))
    except (InvalidOperation, ValueError):
        return None


def _data(no, *caminhos: str) -> date | None:
    """`dhEmi` (NF-e 3.10+) ou `dEmi` (layout antigo)."""
    for caminho in caminhos:
        bruto = _texto(no, caminho)
        if not bruto:
            continue
        try:
            return datetime.fromisoformat(bruto).date()
        except ValueError:
            pass
        try:
            return datetime.strptime(bruto[:10], "%Y-%m-%d").date()
        except ValueError:
            continue
    return None


def _normalizar_ean(bruto: str | None) -> str | None:
    if bruto is None:
        return None
    limpo = re.sub(r"\D", "", bruto.strip())
    if not limpo or bruto.strip().upper() in _SEM_GTIN:
        return None
    # EAN-13/8, UPC-A/E e DUN-14 são os que aparecem em nota de mercado.
    if len(limpo) not in (8, 12, 13, 14):
        return None
    return limpo


def unidade_do_xml(bruto: str | None) -> UnidadeMedida:
    if not bruto:
        return UnidadeMedida.UNIDADE
    return _UNIDADES.get(bruto.strip().upper(), UnidadeMedida.UNIDADE)


def ler_xml(conteudo: bytes) -> dict:
    """Extrai o que interessa do XML, sem tocar no banco.

    Separado de `importar_xml` pra poder testar o parse com um XML de
    exemplo, sem subir banco nenhum.
    """
    if not conteudo:
        raise NotaInvalida("Arquivo vazio.")
    if len(conteudo) > TAMANHO_MAXIMO_XML:
        raise NotaInvalida("Arquivo grande demais pra ser uma NF-e.")

    try:
        raiz = SafeET.fromstring(conteudo)
    except Exception as exc:  # noqa: BLE001 — qualquer falha de parse
        raise NotaInvalida(f"XML ilegível: {exc}") from exc

    # O arquivo pode vir como <nfeProc>, como <NFe> direto, ou já como
    # <infNFe>. Procuramos o infNFe em qualquer um dos três.
    inf = raiz.find(".//n:infNFe", NS)
    if inf is None and raiz.tag.endswith("infNFe"):
        inf = raiz
    if inf is None:
        raise NotaInvalida(
            "Não encontrei infNFe no arquivo. Confirme que é o XML da nota, "
            "e não o DANFE em PDF."
        )

    ide = inf.find("n:ide", NS)
    emit = inf.find("n:emit", NS)
    total = inf.find(".//n:ICMSTot", NS)

    chave = (inf.get("Id") or "").replace("NFe", "").strip() or None

    itens = []
    for det in inf.findall("n:det", NS):
        prod = det.find("n:prod", NS)
        if prod is None:
            continue
        descricao = _texto(prod, "n:xProd") or "(sem descrição)"
        quantidade = _decimal(prod, "n:qCom") or Decimal("0")
        if quantidade <= 0:
            # Item zerado ou só de ajuste fiscal: não gera estoque.
            continue
        itens.append(
            {
                "descricao": descricao[:160],
                "codigo_barras": (
                    _normalizar_ean(_texto(prod, "n:cEAN"))
                    or _normalizar_ean(_texto(prod, "n:cEANTrib"))
                ),
                "codigo_fornecedor": (_texto(prod, "n:cProd") or None),
                "unidade": (_texto(prod, "n:uCom") or None),
                "quantidade": quantidade,
                "valor_unitario": _decimal(prod, "n:vUnCom"),
            }
        )

    if not itens:
        raise NotaInvalida("A nota não tem nenhum item com quantidade.")

    return {
        "chave": chave,
        "numero": _texto(ide, "n:nNF"),
        "serie": _texto(ide, "n:serie"),
        "fornecedor": (_texto(emit, "n:xNome") or None),
        "fornecedor_cnpj": (_texto(emit, "n:CNPJ") or _texto(emit, "n:CPF")),
        "data_emissao": _data(ide, "n:dhEmi", "n:dEmi"),
        "valor_total": _decimal(total, "n:vNF") if total is not None else None,
        "itens": itens,
    }


# ----------------------------------------------------------- importação ----

def importar_xml(db: Session, conteudo: bytes) -> NotaEntrada:
    """Cria o rascunho da nota. **Não mexe no estoque.**"""
    dados = ler_xml(conteudo)

    if dados["chave"]:
        ja_existe = db.scalar(
            select(NotaEntrada).where(NotaEntrada.chave == dados["chave"])
        )
        if ja_existe is not None:
            raise NotaJaImportada(
                f"Nota {dados['numero'] or dados['chave']} já foi importada "
                f"em {ja_existe.importada_em:%d/%m/%Y}."
            )

    nota = NotaEntrada(
        chave=dados["chave"],
        numero=dados["numero"],
        serie=dados["serie"],
        fornecedor=dados["fornecedor"],
        fornecedor_cnpj=dados["fornecedor_cnpj"],
        data_emissao=dados["data_emissao"],
        valor_total=dados["valor_total"],
    )

    for bruto in dados["itens"]:
        # Casa com o catálogo pelo código de barras. Esse é o ganho: o
        # produto que já existe não precisa ser cadastrado nem escolhido
        # numa lista — ele chega reconhecido.
        produto = None
        if bruto["codigo_barras"]:
            produto = db.scalar(
                select(Produto).where(
                    Produto.codigo_barras == bruto["codigo_barras"],
                    Produto.ativo.is_(True),
                )
            )

        nota.itens.append(
            ItemNotaEntrada(
                descricao=bruto["descricao"],
                codigo_barras=bruto["codigo_barras"],
                codigo_fornecedor=bruto["codigo_fornecedor"],
                unidade=bruto["unidade"],
                quantidade=bruto["quantidade"],
                valor_unitario=bruto["valor_unitario"],
                produto_id=produto.id if produto else None,
                # Sugere o preço de venda do último lote do mesmo produto,
                # pra pessoa não redigitar o que já está no sistema.
                preco_venda=_ultimo_preco_venda(db, produto),
            )
        )

    db.add(nota)
    db.commit()
    db.refresh(nota)
    logger.info(
        "NF-e %s importada: %d item(ns), %d já reconhecido(s) pelo EAN",
        nota.numero or nota.chave,
        len(nota.itens),
        sum(1 for i in nota.itens if i.produto_id),
    )
    return nota


def _ultimo_preco_venda(db: Session, produto: Produto | None) -> Decimal | None:
    if produto is None:
        return None
    return db.scalar(
        select(Lote.preco_venda)
        .where(Lote.produto_id == produto.id, Lote.preco_venda.is_not(None))
        .order_by(Lote.id.desc())
        .limit(1)
    )


# --------------------------------------------------------- confirmação ----

def confirmar_nota(
    db: Session, nota_id: int, autor: str | None = None
) -> dict:
    """Transforma os itens conferidos em lotes de verdade.

    Só entra item que tem validade preenchida e não foi marcado como
    ignorado. Os que ficaram sem validade **não** travam a confirmação:
    a nota continua aberta e eles podem ser preenchidos depois. Travar a
    nota inteira porque falta uma data forçaria a pessoa a inventar uma
    validade só pra seguir — e validade inventada é pior que nenhuma.
    """
    nota = db.get(NotaEntrada, nota_id)
    if nota is None:
        raise ValueError(f"Nota {nota_id} não encontrada")

    lotes_criados = produtos_criados = ignorados = sem_validade = 0

    for item in nota.itens:
        if item.lote_id is not None:
            continue  # já lançado numa confirmação anterior
        if item.ignorado:
            ignorados += 1
            continue
        if item.data_validade is None:
            sem_validade += 1
            continue

        produto = db.get(Produto, item.produto_id) if item.produto_id else None
        if produto is None:
            produto = Produto(
                nome=item.descricao,
                codigo_barras=item.codigo_barras,
                unidade_medida=unidade_do_xml(item.unidade),
            )
            db.add(produto)
            db.flush()
            produtos_criados += 1
            item.produto_id = produto.id

        lote = Lote(
            produto_id=produto.id,
            quantidade_atual=item.quantidade,
            data_entrada=nota.data_emissao or date.today(),
            data_validade=item.data_validade,
            fornecedor=nota.fornecedor,
            preco_custo=item.valor_unitario,
            preco_venda=item.preco_venda,
        )
        db.add(lote)
        db.flush()

        db.add(
            MovimentacaoEstoque(
                lote_id=lote.id,
                tipo=TipoMovimentacao.ENTRADA,
                origem=OrigemMovimentacao.NFE,
                quantidade=item.quantidade,
                observacao=f"NF-e {nota.numero or nota.chave or '?'}",
                autor=autor,
                custo_unitario=item.valor_unitario,
                venda_unitaria=item.preco_venda,
            )
        )

        item.lote_id = lote.id
        lotes_criados += 1

    # A nota só fecha quando não sobrou nada pendente.
    if sem_validade == 0:
        nota.confirmada_em = agora_utc()

    db.commit()
    db.refresh(nota)

    return {
        "nota_id": nota.id,
        "lotes_criados": lotes_criados,
        "produtos_criados": produtos_criados,
        "itens_ignorados": ignorados,
        "itens_sem_validade": sem_validade,
    }
