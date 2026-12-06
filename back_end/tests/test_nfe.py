"""Importação do XML da NF-e.

Inclui o teste de segurança (entidade XML maliciosa), que é o que
justifica o `defusedxml`: o arquivo vem de fora, por e-mail, e
`xml.etree` puro aceita um XML de 2 KB que consome toda a memória do PC
da loja.
"""

from __future__ import annotations

from datetime import timedelta
from decimal import Decimal

import pytest
from conftest import HOJE, dec, xml_nfe

from services import nfe


def _enviar(cliente, conteudo: bytes, nome: str = "nota.xml"):
    return cliente.post(
        "/nfe/importar",
        files={"arquivo": (nome, conteudo, "application/xml")},
    )


# ------------------------------------------------------------- parsing ----
def test_le_cabecalho_e_itens():
    dados = nfe.ler_xml(xml_nfe())

    assert dados["numero"] == "1234"
    assert dados["fornecedor"] == "Distribuidora Boa Compra LTDA"
    assert dados["fornecedor_cnpj"] == "12345678000199"
    assert dados["data_emissao"] == HOJE
    assert len(dados["itens"]) == 1

    item = dados["itens"][0]
    assert item["descricao"] == "LEITE INTEGRAL CAIXA 1L"
    assert item["codigo_barras"] == "7891000100103"
    assert item["quantidade"] == Decimal("12.0000")
    assert item["valor_unitario"] == Decimal("4.5000")


def test_sem_gtin_vira_nulo():
    """A SEFAZ escreve literalmente "SEM GTIN" quando não há código."""
    dados = nfe.ler_xml(xml_nfe(itens=[{"cEAN": "SEM GTIN", "xProd": "GRANEL",
                                        "qCom": "1", "vUnCom": "1.00"}]))
    assert dados["itens"][0]["codigo_barras"] is None


def test_ean_com_tamanho_invalido_vira_nulo():
    dados = nfe.ler_xml(xml_nfe(itens=[{"cEAN": "123", "xProd": "X",
                                        "qCom": "1", "vUnCom": "1.00"}]))
    assert dados["itens"][0]["codigo_barras"] is None


def test_item_com_quantidade_zero_e_ignorado():
    """Item de ajuste fiscal não gera estoque."""
    dados = nfe.ler_xml(
        xml_nfe(
            itens=[
                {"xProd": "BRINDE", "qCom": "0", "vUnCom": "0.00"},
                {"xProd": "REAL", "cEAN": "7891000100103", "qCom": "3",
                 "vUnCom": "2.00"},
            ]
        )
    )
    assert [i["descricao"] for i in dados["itens"]] == ["REAL"]


def test_xml_sem_itens_e_recusado():
    with pytest.raises(nfe.NotaInvalida):
        nfe.ler_xml(xml_nfe(itens=[{"xProd": "ZERO", "qCom": "0"}]))


def test_arquivo_que_nao_e_nfe_e_recusado():
    with pytest.raises(nfe.NotaInvalida, match="infNFe"):
        nfe.ler_xml(b"<?xml version='1.0'?><outraCoisa><a/></outraCoisa>")


def test_xml_quebrado_e_recusado():
    with pytest.raises(nfe.NotaInvalida, match="ileg"):
        nfe.ler_xml(b"<nfeProc><sem fechar")


def test_arquivo_vazio_e_recusado():
    with pytest.raises(nfe.NotaInvalida):
        nfe.ler_xml(b"")


def test_bomba_de_entidades_e_recusada():
    """"Billion laughs": um XML pequeno que expande pra gigabytes.

    É o motivo de usar `defusedxml` em vez de `xml.etree`. Sem isso, um
    anexo de e-mail derruba o servidor da loja.
    """
    bomba = b"""<?xml version="1.0"?>
<!DOCTYPE lolz [
 <!ENTITY lol "lol">
 <!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">
 <!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;">
]>
<nfeProc><a>&lol3;</a></nfeProc>"""
    with pytest.raises(nfe.NotaInvalida):
        nfe.ler_xml(bomba)


def test_arquivo_grande_e_recusado():
    with pytest.raises(nfe.NotaInvalida, match="grande"):
        nfe.ler_xml(b"<a/>" * (nfe.TAMANHO_MAXIMO_XML // 2))


def test_mapa_de_unidades_e_conservador():
    """Chutar unidade errada é pior que não chutar: bagunça o estoque
    sem avisar. O que não está no mapa entra como UNIDADE."""
    from models import UnidadeMedida

    assert nfe.unidade_do_xml("KG") == UnidadeMedida.QUILO
    assert nfe.unidade_do_xml("cx") == UnidadeMedida.CAIXA
    assert nfe.unidade_do_xml("BANDEJA") == UnidadeMedida.UNIDADE
    assert nfe.unidade_do_xml(None) == UnidadeMedida.UNIDADE


# ---------------------------------------------------------- importação ----
def test_importar_monta_rascunho_sem_tocar_no_estoque(cliente):
    resposta = _enviar(cliente, xml_nfe())

    assert resposta.status_code == 201, resposta.text
    nota = resposta.json()
    assert nota["fornecedor"] == "Distribuidora Boa Compra LTDA"
    assert len(nota["itens"]) == 1
    assert nota["confirmada_em"] is None

    # nada entrou no estoque ainda
    assert cliente.get("/lotes").json() == []
    assert cliente.get("/produtos").json() == []


def test_item_e_reconhecido_pelo_codigo_de_barras(cliente, criar_produto):
    """O ganho central: produto que já existe chega reconhecido, sem
    precisar ser cadastrado nem escolhido numa lista."""
    produto = criar_produto(nome="Leite Integral 1L",
                            codigo_barras="7891000100103")

    nota = _enviar(cliente, xml_nfe()).json()

    item = nota["itens"][0]
    assert item["produto_id"] == produto["id"]
    assert item["produto_nome"] == "Leite Integral 1L"


def test_sugere_preco_de_venda_do_ultimo_lote(cliente, criar_produto, criar_lote):
    """Pra pessoa não redigitar o que já está no sistema."""
    produto = criar_produto(codigo_barras="7891000100103")
    criar_lote(produto["id"], preco_venda="8.75")

    nota = _enviar(cliente, xml_nfe()).json()

    assert dec(nota["itens"][0]["preco_venda"]) == Decimal("8.75")


def test_nota_duplicada_e_recusada(cliente):
    _enviar(cliente, xml_nfe())
    repetida = _enviar(cliente, xml_nfe())

    assert repetida.status_code == 409
    assert "já foi importada" in repetida.json()["detail"]


def test_xml_invalido_devolve_422(cliente):
    assert _enviar(cliente, b"nao sou xml").status_code == 422


# --------------------------------------------------------- confirmação ----
def test_confirmar_cria_produto_lote_e_movimentacao(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    item = nota["itens"][0]
    validade = HOJE + timedelta(days=20)

    cliente.patch(
        f"/nfe/{nota['id']}/itens/{item['id']}",
        json={"data_validade": str(validade), "preco_venda": "7.50"},
    )
    resultado = cliente.post(f"/nfe/{nota['id']}/confirmar").json()

    assert resultado["lotes_criados"] == 1
    assert resultado["produtos_criados"] == 1
    assert resultado["itens_sem_validade"] == 0

    lotes = cliente.get("/lotes").json()
    assert len(lotes) == 1
    assert dec(lotes[0]["quantidade_atual"]) == Decimal("12")
    assert lotes[0]["data_validade"] == str(validade)
    assert dec(lotes[0]["preco_custo"]) == Decimal("4.50")
    assert dec(lotes[0]["preco_venda"]) == Decimal("7.50")
    assert lotes[0]["fornecedor"] == "Distribuidora Boa Compra LTDA"

    movs = cliente.get(f"/lotes/{lotes[0]['id']}/movimentacoes").json()
    assert movs[0]["tipo"] == "entrada"
    assert movs[0]["origem"] == "nfe"
    assert "1234" in movs[0]["observacao"]


def test_confirmar_usa_produto_existente_sem_duplicar(cliente, criar_produto):
    produto = criar_produto(nome="Leite Integral 1L",
                            codigo_barras="7891000100103")
    nota = _enviar(cliente, xml_nfe()).json()

    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"data_validade": str(HOJE + timedelta(days=10))},
    )
    resultado = cliente.post(f"/nfe/{nota['id']}/confirmar").json()

    assert resultado["produtos_criados"] == 0
    assert len(cliente.get("/produtos").json()) == 1
    assert cliente.get("/lotes").json()[0]["produto_id"] == produto["id"]


def test_item_sem_validade_nao_trava_a_nota(cliente):
    """Travar tudo porque falta uma data obrigaria a pessoa a inventar
    uma validade só pra seguir em frente — e validade inventada é pior
    que nenhuma."""
    nota = _enviar(
        cliente,
        xml_nfe(
            itens=[
                {"xProd": "COM VALIDADE", "cEAN": "7891000100103",
                 "qCom": "5", "vUnCom": "2.00"},
                {"xProd": "SEM VALIDADE", "cEAN": "7891000100110",
                 "qCom": "3", "vUnCom": "1.00"},
            ]
        ),
    ).json()

    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"data_validade": str(HOJE + timedelta(days=15))},
    )
    resultado = cliente.post(f"/nfe/{nota['id']}/confirmar").json()

    assert resultado["lotes_criados"] == 1
    assert resultado["itens_sem_validade"] == 1
    # a nota continua aberta pra terminar depois
    assert cliente.get(f"/nfe/{nota['id']}").json()["confirmada_em"] is None
    assert len(cliente.get("/nfe").json()) == 1


def test_item_ignorado_nao_gera_lote(cliente):
    nota = _enviar(cliente, xml_nfe()).json()

    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"ignorado": True},
    )
    resultado = cliente.post(f"/nfe/{nota['id']}/confirmar").json()

    assert resultado["lotes_criados"] == 0
    assert resultado["itens_ignorados"] == 1
    assert cliente.get("/lotes").json() == []
    # sem pendência, a nota fecha
    assert cliente.get(f"/nfe/{nota['id']}").json()["confirmada_em"] is not None


def test_confirmar_duas_vezes_nao_duplica_lote(cliente):
    """Rede instável e dedo nervoso: o botão vai ser tocado duas vezes."""
    nota = _enviar(cliente, xml_nfe()).json()
    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"data_validade": str(HOJE + timedelta(days=10))},
    )

    primeira = cliente.post(f"/nfe/{nota['id']}/confirmar").json()
    segunda = cliente.post(f"/nfe/{nota['id']}/confirmar").json()

    assert primeira["lotes_criados"] == 1
    assert segunda["lotes_criados"] == 0
    assert len(cliente.get("/lotes").json()) == 1


def test_item_ja_lancado_nao_pode_ser_alterado(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    item_id = nota["itens"][0]["id"]
    cliente.patch(
        f"/nfe/{nota['id']}/itens/{item_id}",
        json={"data_validade": str(HOJE + timedelta(days=10))},
    )
    cliente.post(f"/nfe/{nota['id']}/confirmar")

    resposta = cliente.patch(
        f"/nfe/{nota['id']}/itens/{item_id}",
        json={"data_validade": str(HOJE + timedelta(days=99))},
    )
    assert resposta.status_code == 409


def test_patch_recusa_validade_absurda_no_item(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    resposta = cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"data_validade": "2250-01-01"},
    )
    assert resposta.status_code == 422


# ----------------------------------------------------------- descarte ----
def test_descartar_rascunho(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    assert cliente.delete(f"/nfe/{nota['id']}").status_code == 204
    assert cliente.get("/nfe").json() == []


def test_nao_descarta_nota_que_ja_gerou_lote(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"data_validade": str(HOJE + timedelta(days=10))},
    )
    cliente.post(f"/nfe/{nota['id']}/confirmar")

    assert cliente.delete(f"/nfe/{nota['id']}").status_code == 409


def test_listagem_mostra_so_pendentes_por_padrao(cliente):
    nota = _enviar(cliente, xml_nfe()).json()
    cliente.patch(
        f"/nfe/{nota['id']}/itens/{nota['itens'][0]['id']}",
        json={"ignorado": True},
    )
    cliente.post(f"/nfe/{nota['id']}/confirmar")

    assert cliente.get("/nfe").json() == []
    assert len(cliente.get("/nfe?apenas_pendentes=false").json()) == 1


# ---------------------------------------------- página de importação ----

def test_pagina_de_importacao_abre_sem_token(cliente_sem_token):
    """A página em si é pública: é só HTML, sem dado nenhum dentro.

    Se exigisse token no header, não teria como abri-la no navegador do
    PC — que é o lugar onde o XML da nota chega.
    """
    resposta = cliente_sem_token.get("/importar")
    assert resposta.status_code == 200
    assert resposta.headers["content-type"].startswith("text/html")
    assert "Importar nota fiscal" in resposta.text


def test_pagina_posta_para_a_rota_protegida(cliente_sem_token):
    """O upload que a página faz continua exigindo o token."""
    html = cliente_sem_token.get("/importar").text
    assert "/nfe/importar" in html
    assert "X-API-Token" in html


def test_upload_sem_token_continua_recusado(cliente_sem_token):
    resposta = cliente_sem_token.post(
        "/nfe/importar",
        files={"arquivo": ("nota.xml", xml_nfe(), "text/xml")},
    )
    assert resposta.status_code == 401
