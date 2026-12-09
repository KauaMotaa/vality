# Tema

Quem for mexer no visual do app começa por aqui.

## A regra

**Nenhuma tela escreve `Colors.alguma_coisa`.** Se você precisou de uma
cor, ela já existe aqui ou precisa ser adicionada aqui.

A única exceção é `screens/scanner_screen.dart`: o que está atrás
daquela tela é a imagem da câmera, não uma superfície do tema, e branco
sobre preto é o que se lê em cima de vídeo.

## Por que isto existe

Antes, cada tela escolhia na hora. O resultado:

- **quatro cinzas** diferentes para "texto secundário"
  (`grey.shade600`, `.shade700`, `.shade800` e `Colors.grey`);
- **quatro vermelhos** para "cuidado";
- a mesma régua de urgência escrita em quatro arquivos, e **já tinham
  divergido**: a aba Vencendo pintava de laranja a partir de 3 dias, a
  tela de detalhe a partir de 7. O mesmo lote mudava de cor dependendo
  de onde você olhasse;
- e, principalmente, **modo escuro impossível**. Cor fixa ignora o tema,
  então `grey.shade700` sobre fundo preto simplesmente some.

## Os dois arquivos

### `tema.dart`

Monta o `ThemeData` claro e o escuro a partir de uma cor-semente, e
define o estilo dos componentes: cartão, campo de texto, botão, aviso,
diálogo, etiqueta.

É aqui que mora, por exemplo, o contorno dos campos. Cada
`TextFormField` do app repetia `border: OutlineInputBorder()`; hoje o
padrão vem daqui e o campo só declara o que tem de diferente.

### `cores_estado.dart`

As cores que **significam** alguma coisa: vencido, urgente, atenção,
tranquilo, positivo, neutro. Cada uma é um `ParDeCor` — fundo, conteúdo
e borda juntos, porque separados eles se desencontram.

A tela pede o significado, nunca o tom:

```dart
final estado = context.estados.paraDias(lote.diasParaVencer);
// estado.fundo, estado.conteudo, estado.borda
```

E `context.cores` / `context.textos` são atalhos para o `ColorScheme` e
o `TextTheme`.

## Duas coisas que não se negocia

**Cor nunca aparece sozinha.** Todo estado vem com ícone e texto junto.
Cerca de 8% dos homens não distinguem vermelho de verde, e a lista de
validade é lida às pressas, de longe, sob luz fluorescente. A cor é o
terceiro sinal, não o único.

**O escuro não é o claro invertido.** Fundo escuro faz cor saturada
vibrar e cansar a vista, então lá o conteúdo é claro e dessaturado, e o
fundo é um tom profundo do mesmo matiz. Escurecer o tom do tema claro dá
cinza-sujo.

## O teste

`test/tema_test.dart` calcula o contraste de cada par pela fórmula do
WCAG e exige no mínimo **4,5:1** — nos dois temas, nos seis estados.
Também garante que dois estados não caiam na mesma cor e que a régua de
urgência continue sendo uma só.

Se você adicionar um estado, ele entra no teste sozinho: a lista de
pares está lá dentro. Se escolher um tom bonito e ilegível, o teste
reprova antes de chegar no celular — foi assim que se descobriu que o
`red.shade700` que o app usava não tinha contraste nenhum no escuro.
