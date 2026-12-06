"""Página web mínima pra subir o XML da NF-e.

**Por que existe.** O XML da nota chega por e-mail no computador do
caixa, não no celular. Pedir pra pessoa transferir o arquivo pro Android
só pra importar era o passo que fazia o recurso não ser usado. Aqui ela
abre `http://IP:8000/importar` no navegador do próprio PC, arrasta o
arquivo e pronto — o rascunho aparece no app na hora.

**Sobre o token.** A página em si é pública (não tem dado nenhum dentro
dela), mas o envio vai com o header `X-API-Token`, igual ao app. O token
é digitado uma vez e fica no `localStorage` do navegador daquele PC. Sem
isso, ou a rota de upload ficaria aberta na rede da loja, ou a pessoa
teria que colar o token em cada arquivo.

Sem CDN, sem framework: um arquivo só, que funciona com a internet da
loja caída — que é justamente quando o servidor local continua de pé.
"""

from __future__ import annotations

PAGINA_IMPORTAR = """<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Vality — importar nota fiscal</title>
<style>
  :root { color-scheme: light; }
  * { box-sizing: border-box; }
  body {
    margin: 0; padding: 32px 20px;
    font: 16px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
    background: #f4f6f6; color: #1a2420;
  }
  main { max-width: 620px; margin: 0 auto; }
  h1 { font-size: 22px; margin: 0 0 4px; }
  p.sub { margin: 0 0 24px; color: #5b6b66; font-size: 14px; }
  .cartao {
    background: #fff; border: 1px solid #dde4e2; border-radius: 12px;
    padding: 20px; margin-bottom: 16px;
  }
  label { display: block; font-size: 13px; font-weight: 600; margin-bottom: 6px; }
  input[type=password], input[type=text] {
    width: 100%; padding: 10px 12px; font-size: 15px;
    border: 1px solid #c5d0cd; border-radius: 8px; background: #fff;
  }
  .ajuda { font-size: 12px; color: #6b7a76; margin-top: 6px; }
  #alvo {
    border: 2px dashed #9fb8b1; border-radius: 12px; background: #fff;
    padding: 40px 20px; text-align: center; cursor: pointer;
    transition: background .12s, border-color .12s;
  }
  #alvo.sobre { border-color: #00796b; background: #e4f1ef; }
  #alvo strong { display: block; font-size: 17px; margin-bottom: 4px; }
  #alvo span { font-size: 13px; color: #6b7a76; }
  #saida > div {
    display: flex; gap: 10px; align-items: flex-start;
    padding: 12px 14px; border-radius: 8px; margin-bottom: 8px;
    font-size: 14px; border: 1px solid transparent;
  }
  .ok   { background: #e8f5e9; border-color: #c3e6c6; }
  .erro { background: #fdecea; border-color: #f6cfcb; }
  .indo { background: #eef2f7; border-color: #d8e0ea; }
  .nome { font-weight: 600; }
  .icone { font-size: 17px; line-height: 1.3; }
  footer { font-size: 12px; color: #7b8a86; text-align: center; margin-top: 24px; }
</style>
</head>
<body>
<main>
  <h1>Importar nota fiscal</h1>
  <p class="sub">
    Arraste aqui o XML que o fornecedor mandou. Os itens entram como
    rascunho no app — nada vai pro estoque antes de alguém conferir a
    validade de cada um.
  </p>

  <div class="cartao">
    <label for="token">Senha do sistema (token)</label>
    <input id="token" type="password" autocomplete="off"
           placeholder="cole o token aqui">
    <div class="ajuda">
      É o mesmo que está em Configurações no aplicativo. Fica guardado
      neste navegador, então você digita uma vez só.
    </div>
  </div>

  <div id="alvo" tabindex="0" role="button"
       aria-label="Escolher arquivos XML">
    <strong>Arraste os arquivos XML aqui</strong>
    <span>ou clique pra escolher — pode mandar vários de uma vez</span>
  </div>
  <input id="arquivo" type="file" accept=".xml,text/xml,application/xml"
         multiple hidden>

  <div id="saida" style="margin-top:16px"></div>

  <footer>Vality · estoque e validade</footer>
</main>

<script>
(function () {
  "use strict";

  var CHAVE = "vality_token";
  var campoToken = document.getElementById("token");
  var alvo = document.getElementById("alvo");
  var entrada = document.getElementById("arquivo");
  var saida = document.getElementById("saida");

  campoToken.value = localStorage.getItem(CHAVE) || "";
  campoToken.addEventListener("input", function () {
    localStorage.setItem(CHAVE, campoToken.value.trim());
  });

  function linha(classe, icone, nome, texto) {
    var div = document.createElement("div");
    div.className = classe;

    var i = document.createElement("span");
    i.className = "icone";
    i.textContent = icone;

    var corpo = document.createElement("div");
    var titulo = document.createElement("div");
    titulo.className = "nome";
    titulo.textContent = nome;
    var detalhe = document.createElement("div");
    // textContent, nunca innerHTML: o nome do arquivo e a mensagem do
    // servidor são texto de fora.
    detalhe.textContent = texto;

    corpo.appendChild(titulo);
    corpo.appendChild(detalhe);
    div.appendChild(i);
    div.appendChild(corpo);
    saida.insertBefore(div, saida.firstChild);
    return div;
  }

  function trocar(div, classe, icone, texto) {
    div.className = classe;
    div.firstChild.textContent = icone;
    div.lastChild.lastChild.textContent = texto;
  }

  function mensagemDoErro(dados, status) {
    if (dados && typeof dados.detail === "string") return dados.detail;
    if (status === 401) return "Falta o token. Preencha o campo acima.";
    if (status === 403) return "Token errado. Confira em Configurações no app.";
    if (status === 413) return "Arquivo grande demais pra ser uma nota.";
    return "O servidor respondeu com erro " + status + ".";
  }

  function enviar(arquivo) {
    var token = campoToken.value.trim();
    if (!token) {
      linha("erro", "!", arquivo.name, "Preencha o token antes de enviar.");
      campoToken.focus();
      return;
    }

    var div = linha("indo", "\\u2026", arquivo.name, "Enviando...");
    var corpo = new FormData();
    corpo.append("arquivo", arquivo);

    fetch("/nfe/importar", {
      method: "POST",
      headers: { "X-API-Token": token },
      body: corpo
    }).then(function (resposta) {
      return resposta.json().catch(function () { return null; })
        .then(function (dados) {
          return { ok: resposta.ok, status: resposta.status, dados: dados };
        });
    }).then(function (r) {
      if (!r.ok) {
        trocar(div, "erro", "\\u2715", mensagemDoErro(r.dados, r.status));
        return;
      }
      var n = r.dados || {};
      var itens = (n.itens || []).length;
      var faltam = (n.itens || []).filter(function (i) {
        return !i.data_validade && !i.ignorado;
      }).length;
      trocar(
        div, "ok", "\\u2713",
        "Nota " + (n.numero || n.id) + " de " +
        (n.fornecedor || "fornecedor não informado") + ": " +
        itens + " item(ns). " +
        (faltam > 0
          ? "Agora abra a aba Notas no app e preencha a validade de " +
            faltam + " item(ns)."
          : "Pronta pra confirmar no app.")
      );
    }).catch(function () {
      trocar(
        div, "erro", "\\u2715",
        "Não consegui falar com o servidor. Ele ainda está rodando?"
      );
    });
  }

  function receber(lista) {
    for (var i = 0; i < lista.length; i++) {
      var arq = lista[i];
      if (!/\\.xml$/i.test(arq.name)) {
        linha("erro", "!", arq.name, "Só arquivo .xml da nota fiscal.");
        continue;
      }
      enviar(arq);
    }
  }

  alvo.addEventListener("click", function () { entrada.click(); });
  alvo.addEventListener("keydown", function (e) {
    if (e.key === "Enter" || e.key === " ") { e.preventDefault(); entrada.click(); }
  });
  entrada.addEventListener("change", function () {
    receber(entrada.files);
    entrada.value = "";
  });

  ["dragenter", "dragover"].forEach(function (evento) {
    alvo.addEventListener(evento, function (e) {
      e.preventDefault();
      alvo.classList.add("sobre");
    });
  });
  ["dragleave", "drop"].forEach(function (evento) {
    alvo.addEventListener(evento, function (e) {
      e.preventDefault();
      alvo.classList.remove("sobre");
    });
  });
  alvo.addEventListener("drop", function (e) {
    if (e.dataTransfer && e.dataTransfer.files) receber(e.dataTransfer.files);
  });

  // Arrastar pra fora da moldura não deve fazer o navegador abrir o XML
  // numa aba e perder o que já estava na tela.
  window.addEventListener("dragover", function (e) { e.preventDefault(); });
  window.addEventListener("drop", function (e) { e.preventDefault(); });
})();
</script>
</body>
</html>
"""
