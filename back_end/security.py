"""Autenticação por token.

A API sobe com `--host 0.0.0.0` pra o celular alcançar o PC pelo Wi-Fi
da loja. Sem nenhuma autenticação, qualquer aparelho na mesma rede —
inclusive de cliente, se a senha do Wi-Fi for compartilhada — consegue
mandar `DELETE /produtos/1?forcar=true` e zerar o cadastro. Não é
hipótese de laboratório; é a rede de um mercado.

É de propósito a coisa mais simples que resolve: um token fixo, longo,
comparado em tempo constante. JWT, usuário/senha e refresh token
resolveriam um problema que esta instalação não tem (são duas pessoas e
um servidor na própria loja) e trariam tela de login, expiração de
sessão e suporte pra dar — custo real, benefício nenhum aqui.

O token é obrigatório: ver `config.token_api()` pra entender por que ele
se gera sozinho em vez de deixar a API aberta quando ninguém configurou.
"""

from __future__ import annotations

import logging
import secrets

from fastapi import Header, HTTPException, status

import config

logger = logging.getLogger(__name__)

NOME_HEADER = "X-API-Token"


async def exigir_token(x_api_token: str | None = Header(default=None)) -> None:
    """Dependência do FastAPI usada nas rotas de dados.

    `compare_digest` em vez de `==` pra a comparação não vazar, pelo
    tempo de resposta, quantos caracteres do começo do token estavam
    certos.
    """
    esperado = config.token_api()

    if not x_api_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Falta o header {NOME_HEADER}.",
            headers={"WWW-Authenticate": NOME_HEADER},
        )

    if not secrets.compare_digest(x_api_token.strip(), esperado):
        logger.warning("Tentativa de acesso com token inválido.")
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Token inválido.",
        )


def avisar_token_no_log() -> None:
    """Mostra o token no log do servidor quando ele foi gerado sozinho.

    Sem isso, a instalação fica trancada e sem ninguém saber a chave: o
    `.bat` sobe o servidor numa janela que a pessoa fecha, e o token
    nunca aparece em lugar nenhum.
    """
    import os

    if os.getenv("VALITY_TOKEN", "").strip():
        logger.info("Token da API: definido por variável de ambiente.")
        return

    logger.warning(
        "Token da API gerado automaticamente e salvo em %s\n"
        "    Token: %s\n"
        "    Coloque esse valor em Configurações no app.",
        config.ARQUIVO_TOKEN,
        config.token_api(),
    )
