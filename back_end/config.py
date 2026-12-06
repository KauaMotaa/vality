"""Configuração central do Vality, lida de variáveis de ambiente.

NUNCA coloque senha direto no código — se um dia isso for pro GitHub, a
senha vai junto. Crie um arquivo `.env` (que o `.gitignore` ignora) ou
defina as variáveis no ambiente antes de subir o servidor.

Tudo aqui é lido por **função**, não por atributo de classe, porque
atributo de classe congela o valor no momento do `import`: mudar a
variável de ambiente não teria efeito nenhum sem reiniciar o processo, e
nos testes não daria pra trocar a configuração no meio do caminho.
"""

from __future__ import annotations

import os
import secrets
from functools import lru_cache
from pathlib import Path
from zoneinfo import ZoneInfo

BASE_DIR = Path(__file__).resolve().parent

# ---------------------------------------------------------------- fuso ----

#: Fuso da loja. **Todo horário vai pro banco em UTC** (ver
#: `models.UTCDateTime`); este fuso é usado só na borda: pra agrupar
#: relatório por dia/mês e pra decidir a hora do disparo do alerta.
#: Antes o sistema gravava `datetime.utcnow()` e tratava como se fosse
#: hora local — uma baixa às 22h de segunda era registrada como terça, e
#: qualquer relatório por dia saía torto.
FUSO_LOJA = ZoneInfo(os.getenv("FUSO_LOJA", "America/Sao_Paulo"))


# --------------------------------------------------------------- token ----

ARQUIVO_TOKEN = BASE_DIR / ".vality_token"


@lru_cache(maxsize=1)
def token_api() -> str:
    """Token exigido no header `X-API-Token` em toda rota de dados.

    Ordem: `VALITY_TOKEN` do ambiente; se não existir, lê (ou cria) um
    token aleatório em `.vality_token`.

    O motivo de gerar sozinho em vez de simplesmente deixar aberto
    quando ninguém configurou: a API sobe com `--host 0.0.0.0` na rede
    da loja. Sem token, qualquer celular no mesmo Wi-Fi — inclusive de
    cliente, se a senha for compartilhada — consegue mandar
    `DELETE /produtos/1?forcar=true` e zerar o cadastro. Fechado por
    padrão é a única opção defensável aqui.
    """
    do_ambiente = os.getenv("VALITY_TOKEN", "").strip()
    if do_ambiente:
        return do_ambiente

    if ARQUIVO_TOKEN.exists():
        salvo = ARQUIVO_TOKEN.read_text(encoding="utf-8").strip()
        if salvo:
            return salvo

    novo = secrets.token_urlsafe(24)
    ARQUIVO_TOKEN.write_text(novo, encoding="utf-8")
    return novo


def limpar_cache_token() -> None:
    """Usado pelos testes, que trocam o token entre casos."""
    token_api.cache_clear()


# --------------------------------------------------------------- alerta ----

def dias_alerta() -> int:
    """Janela do alerta de validade, em dias."""
    return int(os.getenv("DIAS_ALERTA", "14"))


def dias_vencido_max() -> int:
    """Quantos dias um lote já vencido continua aparecendo no alerta.

    Sem esse limite, um lote vencido em 1990 que ficou com saldo no
    cadastro aparece na tela de alertas todo dia, pra sempre, e vai
    empurrando o que importa pra baixo. Depois desse prazo ele sai do
    alerta — mas continua no estoque e no painel, porque o problema
    dele é de cadastro, não de validade.
    """
    return int(os.getenv("DIAS_VENCIDO_MAX", "30"))


def hora_disparo() -> tuple[int, int]:
    return int(os.getenv("HORA_DISPARO", "8")), int(os.getenv("MINUTO_DISPARO", "0"))


# -------------------------------------------------------------- backup ----

def backup_dir() -> Path:
    return Path(os.getenv("BACKUP_DIR", str(BASE_DIR / "backups")))


def backup_manter_dias() -> int:
    return int(os.getenv("BACKUP_MANTER_DIAS", "30"))


def backup_hora() -> tuple[int, int]:
    return int(os.getenv("BACKUP_HORA", "22")), int(os.getenv("BACKUP_MINUTO", "0"))


# -------------------------------------------------------------- e-mail ----

class EmailConfig:
    """Configuração do e-mail diário de alerta.

    Tudo em `classmethod` de propósito — ver a nota no topo do arquivo.
    """

    @classmethod
    def host(cls) -> str:
        # Para Gmail: smtp.gmail.com / porta 587
        return os.getenv("SMTP_HOST", "smtp.gmail.com")

    @classmethod
    def porta(cls) -> int:
        return int(os.getenv("SMTP_PORT", "587"))

    @classmethod
    def usuario(cls) -> str:
        """Conta que ENVIA o e-mail."""
        return os.getenv("SMTP_USER", "")

    @classmethod
    def senha(cls) -> str:
        """No Gmail isso NÃO é a senha da conta: é uma "Senha de app" de
        16 caracteres, gerada nas configurações de segurança da conta
        Google."""
        return os.getenv("SMTP_PASSWORD", "")

    @classmethod
    def destinatario(cls) -> str:
        """Quem RECEBE o alerta (pode ser o mesmo e-mail que envia)."""
        return os.getenv("EMAIL_DESTINATARIO", "")

    @classmethod
    def timeout(cls) -> int:
        """Sem timeout, um SMTP que aceita a conexão e não responde
        trava a thread do APScheduler pra sempre — e o alerta diário
        nunca mais sai, sem erro nenhum no log."""
        return int(os.getenv("SMTP_TIMEOUT", "20"))

    @classmethod
    def configurado(cls) -> bool:
        """Se não estiver tudo preenchido, o job não tenta enviar nada."""
        return bool(cls.usuario() and cls.senha() and cls.destinatario())
