from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from datetime import date

from fastapi import (
    Depends,
    FastAPI,
    File,
    HTTPException,
    Query,
    UploadFile,
    status,
)
from fastapi.responses import HTMLResponse
from sqlalchemy import func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload

import config
import models
import schemas
from pagina_importar import PAGINA_IMPORTAR
from database import DATABASE_URL, get_db, migrar
from security import exigir_token
from services import nfe as servico_nfe
from services import relatorios
from services.agendador import iniciar_agendador, parar_agendador
from services.alertas import lotes_vencendo, para_leitura, produtos_em_ruptura
from services.backup import fazer_backup, listar_backups
from services.fonte_venda import (
    FONTES,
    ConflitoDeConcorrencia,
    EstoqueInsuficiente,
    registrar_ajuste,
    registrar_saida_fefo,
)
from services.notificacao import enviar_alerta_validade

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)-8s %(name)s: %(message)s",
)
logger = logging.getLogger("vality")

VERSAO = "2.0.0"


@asynccontextmanager
async def lifespan(app: FastAPI):
    migrar()
    from security import avisar_token_no_log

    avisar_token_no_log()
    iniciar_agendador()
    yield
    parar_agendador()


app = FastAPI(
    title="Vality — controle de estoque com alerta de validade",
    version=VERSAO,
    lifespan=lifespan,
)

#: Toda rota de dados exige o token. Só o healthcheck fica aberto, pra o
#: botão "Testar conexão" do app conseguir distinguir "servidor fora do
#: ar" de "token errado" — se a verificação de rede também exigisse
#: token, as duas falhas apareceriam iguais pra quem está instalando.
protegido = [Depends(exigir_token)]


@app.get("/", tags=["status"])
def healthcheck():
    """Aberto de propósito — ver a nota acima."""
    return {"status": "ok", "servico": "vality", "versao": VERSAO}


@app.get("/importar", response_class=HTMLResponse, tags=["nfe"])
def pagina_de_importacao():
    """Página pra arrastar o XML da nota, aberta no navegador do PC.

    A página é pública porque não traz dado nenhum dentro dela; o
    upload que ela faz continua exigindo o token no header. O XML chega
    por e-mail no computador, não no celular — sem esta página o
    recurso só serviria pra quem transferisse o arquivo pro Android.
    """
    return HTMLResponse(PAGINA_IMPORTAR)


# ================================================================ util ====

def _produto_ativo(db: Session, produto_id: int) -> models.Produto:
    produto = db.get(models.Produto, produto_id)
    if produto is None or not produto.ativo:
        raise HTTPException(404, "Produto não encontrado")
    return produto


def _lote_ativo(db: Session, lote_id: int) -> models.Lote:
    lote = db.get(models.Lote, lote_id)
    if lote is None or not lote.ativo:
        raise HTTPException(404, "Lote não encontrado")
    return lote


def _erro_de_saida(exc: Exception) -> HTTPException:
    if isinstance(exc, ConflitoDeConcorrencia):
        return HTTPException(status.HTTP_409_CONFLICT, str(exc))
    if isinstance(exc, EstoqueInsuficiente):
        return HTTPException(status.HTTP_400_BAD_REQUEST, str(exc))
    return HTTPException(status.HTTP_400_BAD_REQUEST, str(exc))


# ============================================================ produtos ====

@app.post(
    "/produtos",
    response_model=schemas.ProdutoRead,
    status_code=201,
    dependencies=protegido,
    tags=["produtos"],
)
def criar_produto(produto: schemas.ProdutoCreate, db: Session = Depends(get_db)):
    """Cadastra produto.

    Código de barras repetido devolve **409**, não 500. Antes a
    `IntegrityError` do índice único subia sem tratamento e o app
    recebia "Erro ao criar produto (500)", sem dizer que o problema era
    produto já cadastrado.

    Se o código pertence a um produto que foi excluído, ele é
    **reativado** em vez de recusado: o índice único vale pros
    excluídos também, e a pessoa que bipa de novo um item que voltou a
    ser vendido não tem como saber disso.
    """
    if produto.codigo_barras:
        existente = db.scalar(
            select(models.Produto).where(
                models.Produto.codigo_barras == produto.codigo_barras
            )
        )
        if existente is not None and existente.ativo:
            raise HTTPException(
                status.HTTP_409_CONFLICT,
                f"Código de barras já cadastrado para '{existente.nome}'",
            )
        if existente is not None:
            for campo, valor in produto.model_dump().items():
                setattr(existente, campo, valor)
            existente.ativo = True
            existente.excluido_em = None
            db.commit()
            db.refresh(existente)
            return existente

    db_produto = models.Produto(**produto.model_dump())
    db.add(db_produto)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Código de barras já cadastrado"
        ) from None
    db.refresh(db_produto)
    return db_produto


@app.get(
    "/produtos",
    response_model=list[schemas.ProdutoRead],
    dependencies=protegido,
    tags=["produtos"],
)
def listar_produtos(
    busca: str | None = Query(default=None, description="Nome ou código de barras"),
    incluir_excluidos: bool = False,
    db: Session = Depends(get_db),
):
    stmt = select(models.Produto)
    if not incluir_excluidos:
        stmt = stmt.where(models.Produto.ativo.is_(True))
    if busca:
        termo = f"%{busca.strip()}%"
        stmt = stmt.where(
            or_(
                models.Produto.nome.ilike(termo),
                models.Produto.codigo_barras.ilike(termo),
            )
        )
    return list(db.scalars(stmt.order_by(models.Produto.nome)))


@app.get(
    "/produtos/{produto_id}",
    response_model=schemas.ProdutoRead,
    dependencies=protegido,
    tags=["produtos"],
)
def obter_produto(produto_id: int, db: Session = Depends(get_db)):
    return _produto_ativo(db, produto_id)


@app.patch(
    "/produtos/{produto_id}",
    response_model=schemas.ProdutoRead,
    dependencies=protegido,
    tags=["produtos"],
)
def atualizar_produto(
    produto_id: int,
    alteracoes: schemas.ProdutoUpdate,
    db: Session = Depends(get_db),
):
    """Corrige o cadastro sem destruir nada.

    Não existia. Nome digitado errado só se resolvia excluindo o
    produto — e excluir levava o histórico junto pelo cascade.
    """
    produto = _produto_ativo(db, produto_id)
    dados = alteracoes.model_dump(exclude_unset=True)
    for campo, valor in dados.items():
        setattr(produto, campo, valor)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Código de barras já cadastrado"
        ) from None
    db.refresh(produto)
    return produto


@app.delete(
    "/produtos/{produto_id}",
    status_code=204,
    dependencies=protegido,
    tags=["produtos"],
)
def excluir_produto(
    produto_id: int,
    forcar: bool = False,
    db: Session = Depends(get_db),
):
    """Exclusão **lógica** do produto e dos lotes dele.

    Isto é a correção do pior defeito do sistema. Antes era
    `db.delete(produto)` com `cascade="all, delete-orphan"` em cadeia:
    apagar um produto apagava os lotes **e todas as movimentações**.
    Ou seja, destruía exatamente o histórico que o README prometia ser
    imutável e que o painel usa pra dizer quanto já se perdeu por
    vencimento.

    Agora o registro é marcado como inativo: sai de toda listagem, some
    do alerta e do painel, e o histórico continua inteiro.
    """
    produto = _produto_ativo(db, produto_id)

    em_estoque = sum(
        (l.quantidade_atual for l in produto.lotes if l.ativo and l.quantidade_atual > 0),
        start=models.Decimal("0"),
    )
    if em_estoque > 0 and not forcar:
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            f"Produto ainda tem {em_estoque} unidade(s) em estoque",
        )

    agora = models.agora_utc()
    produto.ativo = False
    produto.excluido_em = agora
    for lote in produto.lotes:
        if lote.ativo:
            lote.ativo = False
            lote.excluido_em = agora
    db.commit()
    return None


@app.get(
    "/produtos/{produto_id}/lotes",
    response_model=list[schemas.LoteRead],
    dependencies=protegido,
    tags=["lotes"],
)
def listar_lotes_do_produto(produto_id: int, db: Session = Depends(get_db)):
    """Todos os lotes de um produto, inclusive os já zerados — é o que
    a tela de detalhe usa pra deixar apagar lote antigo."""
    _produto_ativo(db, produto_id)
    return list(
        db.scalars(
            select(models.Lote)
            .where(models.Lote.produto_id == produto_id)
            .where(models.Lote.ativo.is_(True))
            .order_by(models.Lote.data_validade)
        )
    )


@app.post(
    "/produtos/{produto_id}/saida",
    response_model=list[schemas.MovimentacaoRead],
    dependencies=protegido,
    tags=["lotes"],
)
def saida_por_produto(
    produto_id: int,
    saida: schemas.SaidaProdutoRequest,
    db: Session = Depends(get_db),
):
    """Baixa por produto em **FEFO** — sai primeiro o que vence antes.

    É o que a pessoa faz na prateleira sem pensar. O sistema obrigava
    escolher o lote na mão: com três lotes do mesmo iogurte na gôndola,
    era ela quem tinha que lembrar qual vencia primeiro.
    """
    _produto_ativo(db, produto_id)
    try:
        return registrar_saida_fefo(
            db,
            produto_id,
            saida.quantidade,
            tipo=saida.tipo,
            origem=saida.origem,
            observacao=saida.observacao,
            autor=saida.autor,
        )
    except (EstoqueInsuficiente, ConflitoDeConcorrencia, ValueError) as exc:
        raise _erro_de_saida(exc) from exc


# =============================================================== lotes ====

@app.post(
    "/produtos/{produto_id}/lotes",
    response_model=schemas.LoteRead,
    status_code=201,
    dependencies=protegido,
    tags=["lotes"],
)
def criar_lote(
    produto_id: int, lote: schemas.LoteCreate, db: Session = Depends(get_db)
):
    """Registra entrada de mercadoria.

    O lote e a movimentação de ENTRADA entram na **mesma transação**.
    Antes eram dois `commit()` seguidos: se o segundo falhasse, ficava um
    lote em estoque sem nenhum registro de como ele apareceu, e o
    histórico deixava de fechar com o saldo.
    """
    _produto_ativo(db, produto_id)

    db_lote = models.Lote(produto_id=produto_id, **lote.model_dump())
    db.add(db_lote)
    db.flush()

    db.add(
        models.MovimentacaoEstoque(
            lote_id=db_lote.id,
            tipo=models.TipoMovimentacao.ENTRADA,
            origem=models.OrigemMovimentacao.MANUAL,
            quantidade=db_lote.quantidade_atual,
            custo_unitario=db_lote.preco_custo,
            venda_unitaria=db_lote.preco_venda,
        )
    )
    db.commit()
    db.refresh(db_lote)
    return db_lote


@app.get(
    "/lotes",
    response_model=list[schemas.LoteComProduto],
    dependencies=protegido,
    tags=["lotes"],
)
def listar_lotes(
    apenas_com_saldo: bool = True,
    db: Session = Depends(get_db),
):
    stmt = (
        select(models.Lote)
        .options(joinedload(models.Lote.produto))
        .where(models.Lote.ativo.is_(True))
        .order_by(models.Lote.data_validade)
    )
    if apenas_com_saldo:
        stmt = stmt.where(models.Lote.quantidade_atual > 0)
    hoje = date.today()
    return [para_leitura(l, hoje) for l in db.scalars(stmt).unique()]


@app.patch(
    "/lotes/{lote_id}",
    response_model=schemas.LoteRead,
    dependencies=protegido,
    tags=["lotes"],
)
def atualizar_lote(
    lote_id: int, alteracoes: schemas.LoteUpdate, db: Session = Depends(get_db)
):
    """Corrige validade, custo, preço de venda ou fornecedor do lote.

    A operação mais comum do dia a dia — digitar 2027 em vez de 2026 —
    e a que não existia. A única saída era excluir o lote, o que
    apagava o histórico dele junto.
    """
    lote = _lote_ativo(db, lote_id)
    for campo, valor in alteracoes.model_dump(exclude_unset=True).items():
        setattr(lote, campo, valor)
    db.commit()
    db.refresh(lote)
    return lote


@app.post(
    "/lotes/{lote_id}/saida",
    response_model=schemas.MovimentacaoRead,
    dependencies=protegido,
    tags=["lotes"],
)
def registrar_saida(
    lote_id: int, saida: schemas.SaidaRequest, db: Session = Depends(get_db)
):
    """Dá baixa num lote específico, total ou **parcial**."""
    fonte = FONTES.get(saida.origem)
    if fonte is None:
        raise HTTPException(400, f"Origem '{saida.origem}' sem adapter configurado")
    try:
        return fonte.registrar_saida(
            db, lote_id, saida.quantidade, saida.tipo, saida.observacao, saida.autor
        )
    except (EstoqueInsuficiente, ConflitoDeConcorrencia, ValueError) as exc:
        raise _erro_de_saida(exc) from exc


@app.post(
    "/lotes/{lote_id}/ajuste",
    response_model=schemas.MovimentacaoRead | None,
    dependencies=protegido,
    tags=["lotes"],
)
def ajustar_lote(
    lote_id: int, ajuste: schemas.AjusteRequest, db: Session = Depends(get_db)
):
    """Contagem de inventário: "contei e tem 7".

    Grava a diferença como AJUSTE, não como venda. Lançar contagem
    física como venda inventaria faturamento que não houve e contamina
    o relatório de perdas. Devolve `null` quando a contagem confere.
    """
    _lote_ativo(db, lote_id)
    try:
        return registrar_ajuste(
            db, lote_id, ajuste.quantidade_contada, ajuste.observacao, ajuste.autor
        )
    except ValueError as exc:
        raise HTTPException(400, str(exc)) from exc


@app.get(
    "/lotes/{lote_id}/movimentacoes",
    response_model=list[schemas.MovimentacaoRead],
    dependencies=protegido,
    tags=["lotes"],
)
def movimentacoes_do_lote(lote_id: int, db: Session = Depends(get_db)):
    _lote_ativo(db, lote_id)
    return list(
        db.scalars(
            select(models.MovimentacaoEstoque)
            .where(models.MovimentacaoEstoque.lote_id == lote_id)
            .order_by(models.MovimentacaoEstoque.data.desc())
        )
    )


@app.delete(
    "/lotes/{lote_id}", status_code=204, dependencies=protegido, tags=["lotes"]
)
def excluir_lote(lote_id: int, db: Session = Depends(get_db)):
    """Exclusão lógica do lote. Use só pra corrigir cadastro errado —
    pra produto que venceu ou foi vendido, registre a SAÍDA, senão o
    histórico do painel financeiro perde o motivo da baixa.

    Como agora é exclusão lógica, as movimentações continuam no banco:
    o lote sai das telas sem levar o passado dele embora.
    """
    lote = _lote_ativo(db, lote_id)
    lote.ativo = False
    lote.excluido_em = models.agora_utc()
    db.commit()
    return None


# ============================================================= alertas ====

@app.get(
    "/alertas/vencendo",
    response_model=list[schemas.LoteComProduto],
    dependencies=protegido,
    tags=["alertas"],
)
def alertas_vencendo(
    dias: int = Query(default=None, ge=0, le=365),
    dias_vencido_max: int = Query(default=None, ge=0, le=3650),
    db: Session = Depends(get_db),
):
    """O que está perto de vencer, com o nome do produto já embutido.

    `dias` agora é validado (`ge=0`): antes aceitava `-99999` sem
    reclamar. E o resultado tem limite inferior, então lote vencido há
    anos por erro de cadastro não fica entupindo a lista pra sempre.
    """
    hoje = date.today()
    lotes = lotes_vencendo(db, dias=dias, dias_vencido_max=dias_vencido_max)
    return [para_leitura(l, hoje) for l in lotes]


@app.get(
    "/alertas/ruptura",
    response_model=list[schemas.ProdutoEmRuptura],
    dependencies=protegido,
    tags=["alertas"],
)
def alertas_ruptura(db: Session = Depends(get_db)):
    """Produtos abaixo do estoque mínimo.

    O campo `estoque_minimo` existia desde o primeiro commit e nunca
    tinha sido lido por ninguém. Produto que acabou é venda perdida, do
    mesmo jeito que produto vencido é dinheiro no lixo.
    """
    return produtos_em_ruptura(db)


@app.post("/alertas/enviar-agora", dependencies=protegido, tags=["alertas"])
def enviar_alerta_agora(db: Session = Depends(get_db)):
    """Dispara o e-mail de alerta na hora, sem esperar o horário
    agendado. Útil pra testar a configuração de e-mail."""
    if enviar_alerta_validade(db):
        return {"status": "enviado"}
    return {
        "status": "nao_enviado",
        "motivo": "e-mail não configurado ou nenhum lote vencendo",
    }


# ========================================================== relatórios ====

@app.get(
    "/relatorios/painel",
    response_model=schemas.ResumoPainel,
    dependencies=protegido,
    tags=["relatórios"],
)
def painel(
    dias: int = Query(default=None, ge=0, le=365), db: Session = Depends(get_db)
):
    """Os números do painel, calculados aqui.

    Antes o app baixava todos os lotes e somava no celular, com a regra
    de "em risco" duplicada entre o painel e a tela de alertas — as duas
    já tinham divergido na janela de dias.
    """
    return relatorios.resumo_painel(db, dias)


@app.get(
    "/relatorios/perdas",
    response_model=list[schemas.PerdaMensal],
    dependencies=protegido,
    tags=["relatórios"],
)
def perdas(
    meses: int = Query(default=12, ge=1, le=120), db: Session = Depends(get_db)
):
    """Quanto se perdeu por vencimento, mês a mês.

    O README prometia esse número desde o começo ("quanto foi perdido
    por vencimento ao longo do tempo"). O dado estava em
    `MovimentacaoEstoque` e nenhuma rota o lia.
    """
    return relatorios.perdas_mensais(db, meses)


# ================================================================ NF-e ====

@app.post(
    "/nfe/importar",
    response_model=schemas.NotaEntradaRead,
    status_code=201,
    dependencies=protegido,
    tags=["nf-e"],
)
async def importar_nfe(
    arquivo: UploadFile = File(..., description="XML da NF-e de entrada"),
    db: Session = Depends(get_db),
):
    """Lê o XML da nota e monta o rascunho da entrada. **Não** mexe no
    estoque.

    Esta é a rota que elimina a digitação: o XML já traz produto, código
    de barras, quantidade e custo de cada item, e a loja recebe esse
    arquivo de todo fornecedor por obrigação legal. Sobra pra pessoa
    preencher só a validade, que é o único dado que a nota não tem.
    """
    conteudo = await arquivo.read()
    try:
        nota = servico_nfe.importar_xml(db, conteudo)
    except servico_nfe.NotaJaImportada as exc:
        raise HTTPException(status.HTTP_409_CONFLICT, str(exc)) from exc
    except servico_nfe.NotaInvalida as exc:
        raise HTTPException(422, str(exc)) from exc
    return _nota_para_leitura(db, nota)


@app.get(
    "/nfe",
    response_model=list[schemas.NotaEntradaRead],
    dependencies=protegido,
    tags=["nf-e"],
)
def listar_notas(
    apenas_pendentes: bool = True, db: Session = Depends(get_db)
):
    stmt = select(models.NotaEntrada).options(
        joinedload(models.NotaEntrada.itens)
    )
    if apenas_pendentes:
        stmt = stmt.where(models.NotaEntrada.confirmada_em.is_(None))
    stmt = stmt.order_by(models.NotaEntrada.importada_em.desc())
    return [
        _nota_para_leitura(db, n) for n in db.scalars(stmt).unique()
    ]


@app.get(
    "/nfe/{nota_id}",
    response_model=schemas.NotaEntradaRead,
    dependencies=protegido,
    tags=["nf-e"],
)
def obter_nota(nota_id: int, db: Session = Depends(get_db)):
    nota = db.get(models.NotaEntrada, nota_id)
    if nota is None:
        raise HTTPException(404, "Nota não encontrada")
    return _nota_para_leitura(db, nota)


@app.patch(
    "/nfe/{nota_id}/itens/{item_id}",
    response_model=schemas.ItemNotaRead,
    dependencies=protegido,
    tags=["nf-e"],
)
def atualizar_item_nota(
    nota_id: int,
    item_id: int,
    alteracoes: schemas.ItemNotaUpdate,
    db: Session = Depends(get_db),
):
    """Conferência item por item: validade, preço de venda, ignorar."""
    item = db.get(models.ItemNotaEntrada, item_id)
    if item is None or item.nota_id != nota_id:
        raise HTTPException(404, "Item não encontrado nesta nota")
    if item.lote_id is not None:
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            "Item já foi lançado no estoque e não pode mais ser alterado",
        )

    dados = alteracoes.model_dump(exclude_unset=True)
    if "produto_id" in dados and dados["produto_id"] is not None:
        _produto_ativo(db, dados["produto_id"])
    for campo, valor in dados.items():
        setattr(item, campo, valor)
    db.commit()
    db.refresh(item)
    return _item_para_leitura(item)


@app.post(
    "/nfe/{nota_id}/confirmar",
    response_model=schemas.ConfirmacaoNotaResultado,
    dependencies=protegido,
    tags=["nf-e"],
)
def confirmar_nota(
    nota_id: int,
    autor: str | None = Query(default=None, max_length=60),
    db: Session = Depends(get_db),
):
    """Transforma os itens conferidos em lotes de verdade.

    Item sem validade não trava a nota: ela fica aberta pra terminar
    depois. Travar tudo porque falta uma data obrigaria a pessoa a
    inventar uma validade só pra seguir em frente.
    """
    try:
        return servico_nfe.confirmar_nota(db, nota_id, autor)
    except ValueError as exc:
        raise HTTPException(404, str(exc)) from exc


@app.delete(
    "/nfe/{nota_id}", status_code=204, dependencies=protegido, tags=["nf-e"]
)
def descartar_nota(nota_id: int, db: Session = Depends(get_db)):
    """Descarta um rascunho de nota que não vai ser lançado.

    Aqui o `delete` é real, e pode ser: rascunho não é histórico. Os
    itens já lançados viraram lote e movimentação, que ficam.
    """
    nota = db.get(models.NotaEntrada, nota_id)
    if nota is None:
        raise HTTPException(404, "Nota não encontrada")
    if any(i.lote_id is not None for i in nota.itens):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            "Esta nota já gerou lotes no estoque e não pode ser descartada",
        )
    db.delete(nota)
    db.commit()
    return None


def _item_para_leitura(item: models.ItemNotaEntrada) -> schemas.ItemNotaRead:
    return schemas.ItemNotaRead(
        id=item.id,
        descricao=item.descricao,
        codigo_barras=item.codigo_barras,
        codigo_fornecedor=item.codigo_fornecedor,
        unidade=item.unidade,
        quantidade=item.quantidade,
        valor_unitario=item.valor_unitario,
        produto_id=item.produto_id,
        produto_nome=item.produto.nome if item.produto else None,
        data_validade=item.data_validade,
        preco_venda=item.preco_venda,
        ignorado=item.ignorado,
        lote_id=item.lote_id,
    )


def _nota_para_leitura(
    db: Session, nota: models.NotaEntrada
) -> schemas.NotaEntradaRead:
    return schemas.NotaEntradaRead(
        id=nota.id,
        chave=nota.chave,
        numero=nota.numero,
        serie=nota.serie,
        fornecedor=nota.fornecedor,
        fornecedor_cnpj=nota.fornecedor_cnpj,
        data_emissao=nota.data_emissao,
        valor_total=nota.valor_total,
        importada_em=nota.importada_em,
        confirmada_em=nota.confirmada_em,
        itens=[_item_para_leitura(i) for i in nota.itens],
    )


# =============================================================== admin ====

@app.post("/admin/backup", dependencies=protegido, tags=["admin"])
def backup_agora():
    """Backup sob demanda — rode antes de qualquer atualização de código."""
    arquivo = fazer_backup(DATABASE_URL)
    if arquivo is None:
        return {"status": "nao_aplicavel", "motivo": "banco não é SQLite em arquivo"}
    return {
        "status": "ok",
        "arquivo": arquivo.name,
        "tamanho_kb": round(arquivo.stat().st_size / 1024, 1),
    }


@app.get("/admin/backups", dependencies=protegido, tags=["admin"])
def backups_existentes():
    return [
        {
            "arquivo": caminho.name,
            "tamanho_kb": round(caminho.stat().st_size / 1024, 1),
        }
        for caminho in listar_backups()
    ]
