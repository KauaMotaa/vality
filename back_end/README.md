# Vality — backend

Notas técnicas de quem vai mexer no código. O guia de instalação na loja
está em [`../COMO_INSTALAR.md`](../COMO_INSTALAR.md); a visão geral do
projeto, em [`../README.md`](../README.md).

## Modelagem

**Produto** → cadastro fixo (nome, código de barras, categoria, unidade,
estoque mínimo).
**Lote** → cada entrada de mercadoria. A validade fica no lote, não no
produto, porque o mesmo produto pode ter vários lotes com datas
diferentes ao mesmo tempo (compra nova chegou antes da antiga acabar). O
preço de custo e o de venda também são do lote: o fornecedor muda de
preço entre uma nota e outra.
**MovimentacaoEstoque** → log imutável de toda entrada/saída. Nunca é
editado, só inserido — é o histórico de auditoria de como o
`quantidade_atual` do lote chegou onde está. Guarda também o custo e a
venda unitários do momento, para que um reajuste de preço hoje não
reescreva o prejuízo do mês passado.
**NotaEntrada / ItemNotaEntrada** → rascunho de uma NF-e importada.
Existe separado do estoque de propósito: importar não movimenta nada, e
a nota só vira lote quando alguém confere a validade item por item.

Produto e lote têm exclusão lógica (`ativo` + `excluido_em`). Sem isso,
apagar um produto cascateava nos lotes e nas movimentações, e a perda
registrada em agosto desaparecia do relatório.

## Invariantes que o código protege

Estas são as regras que já foram quebradas na prática e hoje têm teste:

- **Quantidade de saída é sempre positiva.** Um `-5` passava e *somava*
  ao estoque, além de entrar no relatório como perda negativa.
- **Baixa usa `UPDATE ... WHERE quantidade_atual = <saldo lido>`** e
  confere o `rowcount`. Dois celulares dando baixa no mesmo lote ao
  mesmo tempo levavam o saldo a ficar errado; agora o segundo recebe
  **409** e refaz.
- **Quantidades são `Decimal`, não `float`.** `0.1 + 0.2` em ponto
  flutuante não é `0.3`, e isso aparecia como saldo fantasma de
  `0.0000000001`. No JSON, `Decimal` sai como **string** — é de
  propósito, e o app sabe ler.
- **Todo `datetime` que chega ao banco é timezone-aware em UTC**, forçado
  por um `TypeDecorator`. Antes havia `datetime.now()` (local) e
  `datetime.utcnow()` (ingênuo) misturados, e a diferença de 3 horas
  colocava uma perda das 22h no mês seguinte.
- **O alerta tem limite inferior.** `lotes_vencendo` filtrava só o teto,
  então um lote vencido havia oito meses ficava preso na lista para
  sempre. Hoje o piso é `DIAS_VENCIDO_MAX` (30 dias por padrão).
- **Entrada e movimentação na mesma transação.** Eram dois commits: se o
  segundo falhasse, o lote existia sem o registro que o explica.

## Por que não integrar direto com DataPro/Stone

Sistema fechado de terceiro (DataPro) não tem API pública auto-serviço, e
a integração real da Stone (Connect 2.0 / POS SDK) exige virar Parceiro
Stone formal — processo longo demais pra um projeto de portfólio. A saída
foi desenhar a origem da baixa de estoque como uma interface
(`FonteDeSaida`, em `services/fonte_venda.py`), com duas implementações
hoje (manual, scanner via app) e espaço pra plugar uma futura API real
sem mexer no resto do sistema.

## Como rodar

```bash
pip install -r requirements.txt
uvicorn main:app --reload
```

Abre `http://localhost:8000/docs` pra testar tudo pelo Swagger. O SQLite
(`estoque.db`) é criado sozinho no primeiro start, junto com o token em
`.vality_token` — que aparece no log e vai no header `X-API-Token`.

No Swagger, cada rota de dados mostra um campo `x-api-token` no topo dos
parâmetros — é ali que o token vai. Sem ele a resposta é **401**; com um
token errado, **403**. A separação é pro app conseguir dizer "faltou
configurar" e "está configurado errado" com mensagens diferentes.

Vale notar que o aviso do e-mail (8h, no servidor) e a notificação no
celular (13h, agendada no próprio Android) são coisas separadas e têm
horários próprios.

## Migrations

O schema é versionado com Alembic e o `upgrade head` roda **na subida do
servidor** (`database.migrar()`). A escolha é deliberada: na loja,
atualizar é copiar a pasta por cima e reiniciar, não rodar comando.

O banco que já estava em produção não tinha `alembic_version`. Então a
primeira coisa que `migrar()` faz é, se encontrar tabelas sem controle de
versão, **estampar** a revisão `0001_baseline` — que reproduz o schema
antigo exatamente como ele estava — e seguir dali. Em banco novo, roda
tudo do zero.

Para criar uma migration:

```bash
alembic revision --autogenerate -m "o que mudou"
```

Cuidados do SQLite que já custaram tempo aqui:

- `ADD COLUMN` não aceita default não-constante. `CURRENT_TIMESTAMP`
  falha; a saída é um `server_default` fixo e um `UPDATE` depois.
- Não existe `ALTER COLUMN`. Mudança de tipo precisaria recriar a tabela
  — e, como a afinidade do SQLite é dinâmica, as migrations só ajustam
  tipo em outros bancos (`if not _e_sqlite()`), sem reconstruir nada na
  loja.
- `render_as_batch=True` no `env.py`, para as operações que realmente
  precisam de recriação.

## Variáveis de ambiente

| Variável | Padrão | O que faz |
|---|---|---|
| `DATABASE_URL` | `sqlite:///<pasta>/estoque.db` | Caminho do banco, absoluto por padrão |
| `VALITY_TOKEN` | gerado em `.vality_token` | Senha da API |
| `DIAS_ALERTA` | `14` | Janela de "está vencendo" |
| `DIAS_VENCIDO_MAX` | `30` | Até quando um vencido continua na lista |
| `FUSO_LOJA` | `America/Sao_Paulo` | Fuso usado nos relatórios e jobs |
| `HORA_DISPARO` / `MINUTO_DISPARO` | `8` / `0` | Quando o e-mail diário sai |
| `BACKUP_DIR` | `<pasta>/backups` | Onde ficam as cópias |
| `BACKUP_MANTER_DIAS` | `30` | Quanto tempo guardar |
| `BACKUP_HORA` / `BACKUP_MINUTO` | `22` / `0` | Quando o backup roda |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `EMAIL_DESTINATARIO` | — | E-mail de alerta; sem `SMTP_USER`/`SMTP_PASSWORD`/`EMAIL_DESTINATARIO`, o envio é só ignorado |
| `SMTP_TIMEOUT` | `20` | Segundos até desistir do SMTP |

## Testes

```bash
pip install -r requirements-dev.txt
python -m pytest tests -q
```

São 130 testes contra um SQLite temporário, criado pelas **mesmas
migrations** que rodam na loja — inclusive um que simula o banco antigo
sem `alembic_version`, com dados dentro, e confere que nada se perde na
adoção.

Vale conhecer dois arquivos:

- `tests/test_regressao_bugs.py` — um teste por bug que já apareceu de
  verdade, com o nome dizendo qual.
- `tests/test_nfe.py` — inclui uma bomba de entidades XML, para garantir
  que o parser continua sendo o `defusedxml`.

O `TestClient` é criado **sem** `with`, de propósito: assim o `lifespan`
não roda e os testes não sobem o agendador nem mexem em backup.

## Endpoints

A lista completa está na tabela do [README do projeto](../README.md#api)
e, sempre atualizada, em `/docs`.

## Próximos passos sugeridos

- Casar item de nota pelo código do fornecedor (`cProd`), e não só pelo
  EAN — fornecedor que vende "SEM GTIN" hoje sempre cai como produto novo
- Rota de giro por produto (média de saída por semana) para sugerir
  quanto comprar
- `SaidaStoneAPI` como terceira implementação de `FonteDeSaida`, se a
  parceria sair
