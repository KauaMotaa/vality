# Vality — controle de estoque com alerta de validade

Sistema que avisa quando produtos estão perto de vencer, construído para um
mercado de bairro e **em uso diário por duas funcionárias** desde outubro de 2026.

<p align="center">
  <img src="docs/img/tela-vencendo.jpeg" width="31%" alt="Alertas por urgência: vermelho já venceu, amarelo está perto">
  <img src="docs/img/tela-produtos.jpeg" width="31%" alt="Catálogo com busca por nome ou código de barras">
  <img src="docs/img/painel-financeiro.jpeg" width="31%" alt="Painel: valor em risco, já perdido e total investido">
</p>

---

## O problema

O Mercado Nordeste perdia mercadoria todo mês por produto vencido descoberto
tarde demais. A conferência era manual: alguém ia até a prateleira, olhava data
por data, e inevitavelmente passava algo.

O sistema de PDV da loja (DataPro) controla venda e emissão fiscal, mas não
acompanha validade por lote. Trocar o PDV inteiro por causa disso não fazia
sentido — o que faltava era uma camada em cima, não um substituto.

## A solução

Um backend local e um app Android. A mercadoria entra de duas formas: bipando
o código de barras, ou **importando o XML da nota fiscal do fornecedor** — que
já traz produto, EAN, quantidade e custo de cada item, deixando só a validade
para alguém preencher. Todo dia às 13h o app avisa o que está perto de vencer,
com nome e quantidade de cada item.

| Chegada | Alerta | Baixa |
|---|---|---|
| XML da nota, ou bipa o código e informa validade e preços | Notificação às 13h com a lista | "Perdi" ou "Vendi", tudo ou parte |

---

## Decisões de arquitetura

### 1. Adapter para a origem das saídas

O objetivo de longo prazo era dar baixa automática a cada venda do PDV. Duas
barreiras: o DataPro não expõe API pública, e a integração com a Stone exige
cadastro formal como parceiro.

Em vez de travar o projeto esperando isso, defini uma interface:

```python
class FonteDeSaida(ABC):
    @abstractmethod
    def registrar_saida(self, db, lote_id, quantidade, tipo): ...
```

Hoje existem `SaidaManual` e `SaidaScanner`. No dia em que a integração for
possível, `SaidaStoneAPI` entra como mais uma implementação — nenhum endpoint
muda. O custo de tomar essa decisão cedo foi quase zero; o custo de não tomar
seria reescrever a camada de movimentação inteira.

### 2. Produto e lote são entidades separadas

O código de barras identifica o **produto**, que é cadastrado uma vez. Cada
chegada vira um **lote**, com sua própria validade, custo, preço de venda e
fornecedor. Um mesmo produto pode ter três lotes com três datas diferentes na
prateleira.

Toda saída também gera um registro em `MovimentacaoEstoque`, que é imutável.
Para que apagar estoque nunca apagasse histórico, produto e lote têm **exclusão
lógica** (`ativo` + `excluido_em`): saem das listas, mas as movimentações ficam
e o painel continua sabendo quanto se perdeu em cada mês, mesmo de produto que
já saiu do catálogo.

### 3. Notificação por agendamento, não por execução em background

A primeira versão usava `workmanager`: o app acordava todo dia, consultava o
servidor e montava o aviso. Funcionava, mas dependia do Android resolver
executar o processo — e, em celulares Samsung com otimização de bateria
agressiva, isso é incerto.

A observação que mudou o desenho: **validade é dado determinístico.** Se um
lote vence dia 30, já se sabe hoje que no dia 23 ele estará a 7 dias de vencer.
Não há nada a descobrir em tempo de execução.

Então o app passou a calcular todas as datas de uma vez e deixar as
notificações agendadas no próprio sistema operacional, com o texto já pronto:

```dart
// o aviso é escrito na perspectiva da data em que vai tocar,
// não da data em que foi agendado
final d = soData(lote.dataValidade).difference(dia).inDays;
```

Resultado: uma dependência a menos, nenhuma execução em background, e o alerta
funciona mesmo com o app fechado há dias. O trade-off é que um produto vendido
depois do agendamento ainda geraria aviso, então toda operação que muda o
estoque dispara o reagendamento (`ReagendarAoMudar.dispare()`) — baixa,
entrada, correção de validade, exclusão e confirmação de nota.

### 4. Backend local, não em nuvem

Custo zero de hospedagem, funciona sem internet e o dado de estoque não sai
da loja. O celular conecta pelo Wi-Fi interno. O endereço do servidor é
configurável dentro do app, então mudança de IP não exige gerar APK novo.

O preço disso é que não existe um time de infraestrutura cuidando do banco, e
por isso duas coisas são automáticas: **backup diário** do SQLite (pela API
nativa de backup, não `copy`, para a cópia sair consistente mesmo com o
servidor em uso) e **migrations do Alembic aplicadas na subida**. Atualizar é
copiar a pasta por cima e reiniciar; o schema se acerta sozinho.

### 5. A entrada pelo XML da nota fiscal

Digitar mercadoria item por item é o que faz um sistema de estoque ser
abandonado na terceira semana. A loja já recebe o XML de toda NF-e por
obrigação legal, e esse arquivo tem quase tudo: descrição, EAN, quantidade,
unidade e custo unitário.

Falta exatamente um dado: a validade. Então o fluxo é de dois passos —
importar monta um **rascunho** que não toca no estoque, e a conferência pede
só a validade de cada item (o preço de venda é sugerido a partir da última
venda daquele produto). Itens sem validade não travam os outros: a nota
continua aberta com o que faltou.

O XML é lido com `defusedxml`, porque arquivo que vem de fora é entrada não
confiável — um XML de 1 KB com entidades aninhadas derruba um parser comum por
consumo de memória.

---

## Stack

**Backend:** Python, FastAPI, SQLAlchemy, SQLite, Alembic, APScheduler, defusedxml
**App:** Flutter, `mobile_scanner`, `flutter_local_notifications`
**Integração:** HTTP REST na rede local, autenticada por token

## Estrutura

```
vality_system/
├── back_end/
│   ├── main.py              # endpoints
│   ├── models.py            # Produto, Lote, Movimentação, NotaEntrada
│   ├── schemas.py           # validação Pydantic
│   ├── security.py          # token no header X-API-Token
│   ├── database.py          # engine, WAL, migrations na subida
│   ├── pagina_importar.py   # página web pra arrastar o XML
│   ├── alembic/versions/    # histórico do schema
│   ├── services/
│   │   ├── fonte_venda.py   # o adapter + FEFO + ajuste de inventário
│   │   ├── alertas.py       # "o que está vencendo" e ruptura
│   │   ├── relatorios.py    # painel e perdas por mês
│   │   ├── nfe.py           # leitura do XML e confirmação da nota
│   │   ├── notificacao.py   # e-mail
│   │   ├── backup.py        # cópia diária do banco
│   │   └── agendador.py     # jobs diários
│   └── tests/               # 130 testes
└── vality_app/
    └── lib/
        ├── models/          # espelham o backend
        ├── services/        # ApiService e NotificacaoService
        ├── widgets/         # diálogos, estados vazios, gráfico de perdas
        └── screens/         # 10 telas
```

## API

Toda rota de dados exige o header `X-API-Token`. Só `GET /` (healthcheck) e
`GET /importar` ficam abertos — o primeiro para o app distinguir "servidor
fora do ar" de "token errado", o segundo porque é só HTML, e o upload que ele
faz continua exigindo o token.

| Método | Rota | O que faz |
|---|---|---|
| `GET` | `/` | Healthcheck (aberto) |
| `POST` | `/produtos` | Cadastra produto |
| `GET` | `/produtos?busca=` | Lista o catálogo, com busca no servidor |
| `PATCH` | `/produtos/{id}` | Corrige nome, categoria, unidade, estoque mínimo |
| `DELETE` | `/produtos/{id}?forcar=` | Exclusão lógica; recusa com 409 se houver estoque |
| `GET` | `/produtos/{id}/lotes` | Lotes de um produto, inclusive zerados |
| `POST` | `/produtos/{id}/lotes` | Registra entrada de mercadoria |
| `POST` | `/produtos/{id}/saida` | Baixa em FEFO: começa pelo lote que vence antes |
| `GET` | `/lotes` | Todos os lotes, com o produto embutido |
| `PATCH` | `/lotes/{id}` | Corrige validade, fornecedor e preços |
| `POST` | `/lotes/{id}/saida` | Dá baixa (perda ou venda), total ou parcial |
| `POST` | `/lotes/{id}/ajuste` | Contagem de inventário: acerta o saldo e registra a diferença |
| `GET` | `/lotes/{id}/movimentacoes` | Histórico do lote |
| `DELETE` | `/lotes/{id}` | Exclusão lógica (correção de cadastro) |
| `GET` | `/alertas/vencendo?dias=14` | O que está perto de vencer |
| `GET` | `/alertas/ruptura` | Produtos abaixo do estoque mínimo |
| `POST` | `/alertas/enviar-agora` | Dispara o e-mail de alerta na hora |
| `GET` | `/relatorios/painel` | Valor em risco, vencido, investido e margem |
| `GET` | `/relatorios/perdas?meses=12` | Quanto se perdeu por vencimento, mês a mês |
| `GET` | `/importar` | Página pra arrastar o XML da nota (aberta) |
| `POST` | `/nfe/importar` | Lê o XML e monta o rascunho, sem tocar no estoque |
| `GET` | `/nfe` | Notas importadas |
| `PATCH` | `/nfe/{id}/itens/{item_id}` | Preenche validade e preço de venda do item |
| `POST` | `/nfe/{id}/confirmar` | Lança no estoque o que está pronto |
| `DELETE` | `/nfe/{id}` | Descarta o rascunho |
| `POST` | `/admin/backup` | Backup do banco agora |
| `GET` | `/admin/backups` | Lista as cópias existentes |

---

## Rodando localmente

```bash
cd back_end
pip install -r requirements.txt
uvicorn main:app --host 0.0.0.0 --port 8000
```

Na primeira subida o servidor cria o banco, aplica as migrations e **gera um
token** em `back_end/.vality_token`, imprimindo-o no log. Esse é o valor que
vai em Configurações no app. Para fixar um token próprio, use a variável de
ambiente `VALITY_TOKEN`.

Documentação interativa em `http://localhost:8000/docs`; página de importação
de nota em `http://localhost:8000/importar`.

```bash
cd vality_app
flutter pub get
flutter run
```

No app, em Configurações, aponte para `http://SEU_IP:8000`, cole o token e
informe quem está operando (o nome vai junto em cada movimentação).

## Testes

```bash
cd back_end
pip install -r requirements-dev.txt
python -m pytest tests -q          # 130 testes

cd ../vality_app
flutter analyze --fatal-infos
flutter test                       # 47 testes
```

Os testes do backend rodam contra um SQLite temporário, criado pelas mesmas
migrations que rodam na loja. Há um arquivo dedicado,
`tests/test_regressao_bugs.py`, com um teste por bug que já apareceu de
verdade: saída com quantidade negativa inflando o estoque, perda que
desaparecia do relatório quando o produto era excluído, lote vencido há meses
que ficava preso no alerta para sempre, e `datetime` sem fuso chegando ao
banco.

---

## Próximos passos

- Baixa automática pelo PDV (`SaidaStoneAPI`), quando a integração for viável
- Relatório de giro por produto e sugestão de quanto comprar
- Casar item de nota por código do fornecedor, não só por EAN, para o
  reconhecimento acertar também quem vende sem GTIN
- Etiqueta de promoção para o que está perto de vencer

---

Feito por [Kauã Ribeiro Mota](https://github.com/KauaMotaa) —
estudante de Engenharia de Software na UniCatólica (Palmas, TO).
