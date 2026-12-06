# Vality — guia de instalação

## Onde cada arquivo vai

### Backend (`back_end/`)
```
back_end/
├── main.py
├── database.py
├── models.py
├── schemas.py
├── config.py
├── security.py
├── pagina_importar.py
├── alembic.ini
├── requirements.txt
├── iniciar_vality.bat      ← rodar na mão (mostra erro)
├── vality_servico.bat      ← usado pelo Agendador de Tarefas
├── alembic/
│   ├── env.py
│   └── versions/           ← histórico do schema; não apagar
└── services/
    ├── __init__.py
    ├── fonte_venda.py
    ├── alertas.py
    ├── relatorios.py
    ├── nfe.py
    ├── notificacao.py
    ├── backup.py
    └── agendador.py
```

**Atenção:** sem pasta dentro de pasta. Os arquivos ficam direto em
`C:\Users\Nordeste\Documents\back_end`, não em `back_end\back_end`.

Três coisas **não** vêm no pacote e nascem na própria máquina da loja:
`estoque.db` (o banco), `.vality_token` (a senha) e `backups/`. Em
atualização, não sobrescreva nenhuma delas.

### App (`vality_app/lib/`)
```
lib/
├── main.dart
├── config/
│   └── api_config.dart
├── models/
│   ├── produto.dart
│   ├── lote.dart
│   └── nota_entrada.dart
├── utils/
│   └── formato.dart
├── services/
│   ├── api_service.dart
│   └── notificacao_service.dart
├── widgets/
│   ├── dialogo_baixa.dart
│   ├── estado_vazio.dart
│   └── barras_perdas.dart
└── screens/
    ├── home_screen.dart
    ├── produtos_vencendo_screen.dart
    ├── produtos_screen.dart
    ├── nova_entrada_screen.dart
    ├── detalhe_produto_screen.dart
    ├── notas_screen.dart
    ├── conferir_nota_screen.dart
    ├── dashboard_screen.dart
    ├── scanner_screen.dart
    └── configuracao_screen.dart
```

O `AndroidManifest.xml` vai em `android/app/src/main/`
e o `build.gradle.kts` em `android/app/`.

---

## Instalar o backend (PC do mercado)

```
cd /d "C:\Users\Nordeste\Documents\back_end"
python -m pip install -r requirements.txt
python -m uvicorn main:app --host 0.0.0.0 --port 8000
```

Se `python` não for reconhecido, use o caminho completo:
`C:\Users\Nordeste\AppData\Local\Programs\Python\Python315\python.exe`

Deu certo quando aparecer `Uvicorn running on http://0.0.0.0:8000`.
Confira em `http://localhost:8000/docs`.

### Anotar o token

Na primeira vez, o log mostra uma linha assim:

```
Token da API gerado automaticamente e salvo em ...\back_end\.vality_token
    Token: xK3p9fQ...
    Coloque esse valor em Configurações no app.
```

Esse é o valor que vai no app, em Configurações. Ele fica salvo no
arquivo `.vality_token` da mesma pasta, então nas próximas subidas é
sempre o mesmo. Para trocar, apague o arquivo e reinicie — e lembre de
atualizar nos dois celulares.

Sem o token, a API responde **401** em tudo que é dado. Isso é
proposital: a rede Wi-Fi da loja tem o celular do cliente que pede a
senha do Wi-Fi.

### Descobrir o IP da máquina
```
ipconfig
```
Anote o **Endereço IPv4** (ex.: 192.168.0.15). É o que vai no app.

---

## Gerar o APK

```
cd C:\Users\kmota\Documents\vality_system\vality_app
flutter pub get
flutter build apk --release --split-per-abi
```

Sai um arquivo por arquitetura em `build\app\outputs\flutter-apk\`.
Celular Android de hoje usa o **arm64-v8a** (uns 25 MB); o `armeabi-v7a`
só serve pra aparelho antigo. Sem o `--split-per-abi` sai um único
arquivo de 69 MB com as três dentro — funciona, mas é bem mais chato de
transferir.

**Não misture os dois formatos.** O `--split-per-abi` soma um
deslocamento ao versionCode (o arm64 virou `2002`, não `2`). Depois de
instalar um desses, o APK único de versionCode `2` conta como versão
**mais antiga** e o aparelho recusa. Escolha um formato e fique nele.

### Subir a versão a cada APK

Em `pubspec.yaml`, o número depois do `+`:

```
version: 2.0.0+2
```

Esse `+2` é o versionCode, o número que o Android compara. Se ele não
subir, a instalação por cima pode ser recusada sem dizer o motivo de
verdade — a mensagem é só "app não instalado".

**O app não usa mais o `workmanager`.** Se ele ainda estiver no
`pubspec.yaml`, remova:
```
flutter pub remove workmanager
flutter clean
flutter pub get
```

---

## Instalar no celular

**Pelo cabo, que é o caminho sem bloqueio nenhum.** Ative a depuração
USB no aparelho (Configurações → Sobre o telefone → Informações de
software → toque 7× em "Número de versão"; depois Opções do
desenvolvedor → Depuração USB), ligue o cabo, autorize o PC no popup que
aparece no celular, e:

```
adb install -r "C:\Users\kmota\Documents\vality_system\apk\vality-2.0.0-arm64.apk"
```

O `-r` atualiza por cima e **mantém as configurações** do app (endereço,
token, operador), porque a assinatura é a mesma. Por esse caminho não
existe Play Protect, nem permissão de fonte desconhecida, nem Bloqueador
automático.

O `adb` fica em `C:\Users\kmota\AppData\Local\Android\Sdk\platform-tools`.

**Pelo arquivo, se não tiver cabo.** Aí são três bloqueios diferentes, e
desligar um não desliga os outros:

1. **Permissão por aplicativo.** Quem instala é o app que abriu o
   arquivo. Configurações → Apps → *(WhatsApp, Meus Arquivos, Drive — o
   que você usou)* → **Instalar apps desconhecidos** → ativar.
2. **Bloqueador automático** (Samsung, One UI 6.1+). Configurações →
   Segurança e privacidade → **Bloqueador automático** → desativar. Ele
   barra qualquer instalação de fora da Play Store e ignora o que foi
   feito no Play Protect.
3. **Play Protect.** Play Store → foto do perfil → Play Protect →
   engrenagem → desativar a verificação.

Evite mandar o APK por **WhatsApp**: ele mexe no nome do arquivo e o
instalador passa a reclamar de "pacote inválido" sem explicar o que
houve. Cabo USB ou Google Drive são mais confiáveis. Pra conferir se o
arquivo chegou inteiro, compare com o `.sha1` que sai junto do build.

**Quando nada funciona:** desinstale a versão antiga e instale a nova. Só
as configurações do app se perdem (30 segundos pra refazer) — o estoque
está no banco do PC, não no celular.

---

## Configurar o app

1. Abrir o app → ⚙️ Configurações
2. Endereço do servidor: `http://192.168.0.15:8000` (o IP do passo acima)
3. Token: o valor que apareceu no log do servidor
4. Quem está operando: o nome de quem usa aquele celular — ele vai junto
   em cada movimentação, então o histórico diz quem deu a baixa
5. **Testar conexão** → tem que dar verde nos dois passos (servidor e token)
6. Voltar e tocar no **sininho** pra ligar as notificações

Nos celulares Samsung, deixar o app como **Irrestrito** na bateria:
Configurações → Bateria → Limites de uso em segundo plano.

---

## Importar a nota fiscal pelo PC

O XML do fornecedor chega por e-mail no computador, não no celular. No
navegador do próprio PC:

```
http://192.168.0.15:8000/importar
```

Cole o token uma vez (fica guardado naquele navegador) e arraste os
arquivos XML. Pode mandar vários de uma vez. Nada entra no estoque
nesse momento: os itens ficam como rascunho na aba **Notas** do app,
esperando a validade de cada um.

Dá pra abrir esse endereço do próprio celular também, se o arquivo
estiver nele.

---

## Rodar sozinho junto com o Windows

Agendador de Tarefas → **Criar Tarefa** (não a básica).

- **Geral:** marcar "Executar estando o usuário conectado ou não"
  e "Executar com privilégios mais altos"
- **Disparadores:** Ao iniciar o computador, atrasar 30 segundos
- **Ações:** programa `C:\Users\Nordeste\Documents\back_end\vality_servico.bat`
  e, no campo **Iniciar em**, `C:\Users\Nordeste\Documents\back_end`
- **Condições:** desmarcar "somente se estiver ligado na fonte"
- **Configurações:** reiniciar a cada 1 minuto, até 3 tentativas

O campo **Iniciar em** continua valendo para os logs e para o `.bat`
achar o Python, mas o banco não depende mais dele: o caminho do
`estoque.db` agora é calculado a partir da pasta do próprio código. Antes,
subir o servidor de outra pasta criava um banco vazio em outro lugar e
parecia que os produtos tinham sumido.

---

## Atualizar para uma versão nova

1. Copiar a pasta nova por cima da antiga, **sem apagar** `estoque.db`,
   `.vality_token` e `backups/`
2. `python -m pip install -r requirements.txt` (pode ter dependência nova)
3. Reiniciar o serviço

As mudanças de banco são aplicadas sozinhas na subida (Alembic). O log
mostra o que rodou. Se der erro de migration, o servidor não sobe — e é
melhor assim do que subir com o banco meio convertido; o backup mais
recente está em `backups/`.

---

## Backup

Agora é automático: todo dia às 22h o servidor grava uma cópia datada em
`back_end\backups\`, e apaga as com mais de 30 dias. A cópia é feita pela
API de backup do SQLite, não por `copy`, então sai consistente mesmo com
alguém usando o app na hora.

Para forçar um backup antes de uma atualização, pelo Swagger
(`http://localhost:8000/docs`) chame `POST /admin/backup`. A lista do que
existe está em `GET /admin/backups`.

Restaurar é parar o servidor, copiar o arquivo escolhido de `backups\`
sobre o `estoque.db` e subir de novo.

Pra achar bancos duplicados no PC:
```
dir /s C:\Users\Nordeste\estoque.db
```
O que tiver data mais recente é o que está em uso.
