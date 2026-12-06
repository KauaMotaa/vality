"""Monta e envia o e-mail diário de alerta de validade."""

from __future__ import annotations

import logging
import smtplib
from datetime import date
from decimal import Decimal
from email.message import EmailMessage
from html import escape

from sqlalchemy.orm import Session

import config
from models import Lote
from services.alertas import lotes_vencendo

logger = logging.getLogger(__name__)


def _dias_para_vencer(lote: Lote, hoje: date) -> int:
    return (lote.data_validade - hoje).days


def moeda(valor: Decimal | None) -> str:
    """R$ 1.234,56 — com ponto de milhar e vírgula de centavo.

    Antes a formatação era um `str.replace` no HTML pronto, trocando
    ponto por vírgula no fim da função. Funcionava por sorte: bastava um
    valor de linha coincidir com o total pra ele ser reescrito também.
    """
    if valor is None:
        return "—"
    inteiro, _, centavos = f"{valor:.2f}".partition(".")
    negativo = inteiro.startswith("-")
    inteiro = inteiro.lstrip("-")
    grupos = []
    while len(inteiro) > 3:
        grupos.insert(0, inteiro[-3:])
        inteiro = inteiro[:-3]
    grupos.insert(0, inteiro)
    return f"{'-' if negativo else ''}R$ {'.'.join(grupos)},{centavos}"


def quantidade(valor: Decimal) -> str:
    """3 vira "3"; 1.500 vira "1,5" — sem zeros à direita pendurados."""
    return format(valor.normalize(), "f").replace(".", ",")


def _situacao(dias: int) -> tuple[str, str]:
    if dias < 0:
        return f"VENCIDO há {-dias} dia(s)", "#c62828"
    if dias == 0:
        return "Vence HOJE", "#e65100"
    if dias == 1:
        return "Vence amanhã", "#e65100"
    return f"Vence em {dias} dias", "#f9a825"


def montar_corpo(lotes: list[Lote], hoje: date | None = None) -> str:
    """Monta o HTML do e-mail com os lotes, ordenados por urgência.

    Todo texto que vem do banco passa por `escape()`. O nome do produto
    é digitado por pessoas e, antes, era interpolado cru no HTML — um
    produto chamado `Leite <b>` quebrava o layout do e-mail, e um nome
    mal-intencionado faria pior.

    Também não recebe mais `Session`: o produto já vem no lote pelo
    `joinedload` de `lotes_vencendo`. Antes era um `db.get(Produto, ...)`
    por linha, dentro do loop.
    """
    hoje = hoje or date.today()
    ordenados = sorted(lotes, key=lambda l: _dias_para_vencer(l, hoje))

    linhas = []
    for lote in ordenados:
        dias = _dias_para_vencer(lote, hoje)
        situacao, cor = _situacao(dias)
        celula = (
            'style="padding:8px;border-bottom:1px solid #eee"'
        )
        linhas.append(
            "<tr>"
            f"<td {celula}>{escape(lote.produto.nome)}</td>"
            f'<td style="padding:8px;border-bottom:1px solid #eee;'
            f'color:{cor};font-weight:bold">{escape(situacao)}</td>'
            f"<td {celula}>{lote.data_validade:%d/%m/%Y}</td>"
            f"<td {celula}>{quantidade(lote.quantidade_atual)} "
            f"{escape(lote.produto.unidade_medida.value)}</td>"
            f"<td {celula}>{moeda(lote.valor_custo or None)}</td>"
            f"<td {celula}>{moeda(lote.valor_venda or None)}</td>"
            "</tr>"
        )

    total_custo = sum((l.valor_custo for l in lotes), Decimal("0"))
    total_venda = sum((l.valor_venda for l in lotes), Decimal("0"))
    margem = total_venda - total_custo

    cabecalho = "".join(
        f'<th style="padding:8px;text-align:left">{escape(t)}</th>'
        for t in ("Produto", "Situação", "Validade", "Qtd", "Custo", "Venda")
    )

    return f"""
    <html><body style="font-family:Arial,sans-serif;color:#333">
      <h2>Alerta de validade — {hoje:%d/%m/%Y}</h2>
      <p>{len(lotes)} lote(s) precisam de atenção nos próximos
         {config.dias_alerta()} dias.</p>
      <table style="border-collapse:collapse;width:100%">
        <tr style="background:#f5f5f5">{cabecalho}</tr>
        {''.join(linhas)}
      </table>
      <p style="margin-top:16px">
        <strong>Custo em risco: {moeda(total_custo)}</strong><br>
        Se vender tudo: {moeda(total_venda)}<br>
        <strong>Margem que se perde se nada for feito:
          {moeda(margem)}</strong>
      </p>
      <p style="color:#888;font-size:12px">Enviado automaticamente pelo Vality.</p>
    </body></html>
    """


def enviar_alerta_validade(db: Session) -> bool:
    """Busca os lotes vencendo e manda o e-mail. Retorna True se enviou."""
    if not config.EmailConfig.configurado():
        logger.warning("E-mail não configurado — alerta não enviado.")
        return False

    lotes = lotes_vencendo(db)
    if not lotes:
        logger.info("Nenhum lote vencendo. E-mail não enviado.")
        return False

    msg = EmailMessage()
    msg["Subject"] = f"[Vality] {len(lotes)} produto(s) vencendo"
    msg["From"] = config.EmailConfig.usuario()
    msg["To"] = config.EmailConfig.destinatario()
    msg.set_content(
        f"{len(lotes)} lote(s) vencendo nos próximos "
        f"{config.dias_alerta()} dias. Abra em um cliente que suporte HTML."
    )
    msg.add_alternative(montar_corpo(lotes), subtype="html")

    try:
        # O timeout é o ponto importante: sem ele, um SMTP que aceita a
        # conexão e nunca responde trava a thread do APScheduler pra
        # sempre, e o alerta diário simplesmente nunca mais sai — sem
        # erro nenhum no log pra indicar o motivo.
        with smtplib.SMTP(
            config.EmailConfig.host(),
            config.EmailConfig.porta(),
            timeout=config.EmailConfig.timeout(),
        ) as smtp:
            smtp.starttls()
            smtp.login(config.EmailConfig.usuario(), config.EmailConfig.senha())
            smtp.send_message(msg)
        logger.info("Alerta enviado para %s", config.EmailConfig.destinatario())
        return True
    except Exception:
        logger.exception("Falha ao enviar o e-mail de alerta")
        return False
