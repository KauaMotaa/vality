"""Autenticação por token.

Era o risco prático mais sério: a API sobe com `--host 0.0.0.0` no Wi-Fi
da loja e qualquer celular na mesma rede conseguia
`DELETE /produtos/1?forcar=true`.
"""

from __future__ import annotations

import pytest

ROTAS_PROTEGIDAS = [
    ("get", "/produtos"),
    ("get", "/lotes"),
    ("get", "/alertas/vencendo"),
    ("get", "/alertas/ruptura"),
    ("get", "/relatorios/painel"),
    ("get", "/relatorios/perdas"),
    ("get", "/nfe"),
    ("post", "/produtos"),
    ("delete", "/produtos/1"),
    ("delete", "/lotes/1"),
    ("post", "/admin/backup"),
]


@pytest.mark.parametrize(("metodo", "rota"), ROTAS_PROTEGIDAS)
def test_sem_token_devolve_401(cliente_sem_token, metodo, rota):
    resposta = getattr(cliente_sem_token, metodo)(rota)
    assert resposta.status_code == 401, f"{metodo.upper()} {rota} ficou aberta"


@pytest.mark.parametrize(("metodo", "rota"), ROTAS_PROTEGIDAS)
def test_token_errado_devolve_403(cliente_sem_token, metodo, rota):
    resposta = getattr(cliente_sem_token, metodo)(
        rota, headers={"X-API-Token": "chute"}
    )
    assert resposta.status_code == 403, f"{metodo.upper()} {rota} aceitou token errado"


def test_healthcheck_fica_aberto(cliente_sem_token):
    """De propósito: é o que deixa o app distinguir "servidor fora do ar"
    de "token errado" na tela de Configurações. Se a checagem de rede
    também exigisse token, as duas falhas apareceriam iguais pra quem
    está instalando."""
    resposta = cliente_sem_token.get("/")
    assert resposta.status_code == 200
    assert resposta.json()["status"] == "ok"


def test_token_e_comparado_inteiro(cliente_sem_token):
    """Prefixo certo não passa."""
    resposta = cliente_sem_token.get(
        "/produtos", headers={"X-API-Token": "token-de-tes"}
    )
    assert resposta.status_code == 403
