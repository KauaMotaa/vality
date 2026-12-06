"""Infraestrutura dos testes.

A variável `DATABASE_URL` é definida **antes** de importar `database`,
porque o engine é criado no import do módulo. O banco é um arquivo
temporário (não `:memory:`) pra o comportamento ser o mesmo da loja,
inclusive o WAL e o `busy_timeout`.
"""

from __future__ import annotations

import os
import sys
import tempfile
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path

import pytest

BACK_END = Path(__file__).resolve().parent.parent
if str(BACK_END) not in sys.path:
    sys.path.insert(0, str(BACK_END))

_PASTA = Path(tempfile.mkdtemp(prefix="vality-teste-"))
os.environ["DATABASE_URL"] = f"sqlite:///{(_PASTA / 'teste.db').as_posix()}"
os.environ["VALITY_TOKEN"] = "token-de-teste"
os.environ["DIAS_ALERTA"] = "14"
os.environ["DIAS_VENCIDO_MAX"] = "30"
os.environ["FUSO_LOJA"] = "America/Sao_Paulo"
# Garante que nenhum teste tente mandar e-mail de verdade.
for _v in ("SMTP_USER", "SMTP_PASSWORD", "EMAIL_DESTINATARIO"):
    os.environ.pop(_v, None)

from fastapi.testclient import TestClient  # noqa: E402

import config  # noqa: E402
from database import criar_tabelas, engine  # noqa: E402
from main import app  # noqa: E402
from models import Base  # noqa: E402

TOKEN = "token-de-teste"
HOJE = date.today()


@pytest.fixture(autouse=True)
def banco_limpo():
    """Cada teste começa com o schema zerado.

    `criar_tabelas` (metadata) em vez de Alembic: as migrations têm
    teste próprio em `test_migrations.py`. Aqui o que importa é o
    schema final, e `create_all` é muito mais rápido.
    """
    config.limpar_cache_token()
    Base.metadata.drop_all(bind=engine)
    criar_tabelas()
    yield
    Base.metadata.drop_all(bind=engine)


@pytest.fixture
def cliente() -> TestClient:
    """TestClient já autenticado.

    Sem o `with`: entrar no contexto rodaria o `lifespan`, que sobe o
    APScheduler e aplica migrations — nada disso é desejável num teste
    unitário de endpoint.
    """
    c = TestClient(app)
    c.headers.update({"X-API-Token": TOKEN})
    return c


@pytest.fixture
def cliente_sem_token() -> TestClient:
    return TestClient(app)


@pytest.fixture
def sessao():
    """Sessão de banco pra montar cenário ou conferir o que a API fez."""
    from database import SessionLocal

    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


# --------------------------------------------------------------- ajudas ----

@pytest.fixture
def criar_produto(cliente):
    def _criar(nome="Iogurte Morango", codigo_barras=None, **extra):
        corpo = {"nome": nome, "codigo_barras": codigo_barras, **extra}
        resposta = cliente.post("/produtos", json=corpo)
        assert resposta.status_code == 201, resposta.text
        return resposta.json()

    return _criar


@pytest.fixture
def criar_lote(cliente):
    def _criar(
        produto_id,
        quantidade="10",
        dias_para_vencer=5,
        preco_custo="4.50",
        preco_venda="7.90",
        **extra,
    ):
        corpo = {
            "quantidade_atual": str(quantidade),
            "data_validade": str(HOJE + timedelta(days=dias_para_vencer)),
            "preco_custo": preco_custo,
            "preco_venda": preco_venda,
            **extra,
        }
        resposta = cliente.post(f"/produtos/{produto_id}/lotes", json=corpo)
        assert resposta.status_code == 201, resposta.text
        return resposta.json()

    return _criar


def dec(valor) -> Decimal:
    """Compara número que voltou do JSON sem sofrer com float."""
    return Decimal(str(valor))


# ------------------------------------------------------------- NF-e XML ----

def xml_nfe(
    chave: str = "4126" + "0" * 40,
    numero: str = "1234",
    fornecedor: str = "Distribuidora Boa Compra LTDA",
    itens: list[dict] | None = None,
) -> bytes:
    """Monta um XML de NF-e no formato que a SEFAZ emite."""
    if itens is None:
        itens = [
            {
                "cProd": "A1",
                "cEAN": "7891000100103",
                "xProd": "LEITE INTEGRAL CAIXA 1L",
                "uCom": "UN",
                "qCom": "12.0000",
                "vUnCom": "4.5000",
            }
        ]

    blocos = []
    for i, item in enumerate(itens, start=1):
        blocos.append(
            f"""
    <det nItem="{i}">
      <prod>
        <cProd>{item.get('cProd', '')}</cProd>
        <cEAN>{item.get('cEAN', '')}</cEAN>
        <xProd>{item.get('xProd', '')}</xProd>
        <uCom>{item.get('uCom', 'UN')}</uCom>
        <qCom>{item.get('qCom', '1')}</qCom>
        <vUnCom>{item.get('vUnCom', '1.00')}</vUnCom>
      </prod>
    </det>"""
        )

    return f"""<?xml version="1.0" encoding="UTF-8"?>
<nfeProc xmlns="http://www.portalfiscal.inf.br/nfe" versao="4.00">
 <NFe>
  <infNFe Id="NFe{chave}" versao="4.00">
   <ide>
     <nNF>{numero}</nNF>
     <serie>1</serie>
     <dhEmi>{HOJE.isoformat()}T10:15:00-03:00</dhEmi>
   </ide>
   <emit>
     <CNPJ>12345678000199</CNPJ>
     <xNome>{fornecedor}</xNome>
   </emit>
   {''.join(blocos)}
   <total><ICMSTot><vNF>540.00</vNF></ICMSTot></total>
  </infNFe>
 </NFe>
</nfeProc>
""".encode("utf-8")
