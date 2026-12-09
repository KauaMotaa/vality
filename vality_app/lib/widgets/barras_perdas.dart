import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';

/// Histórico de perdas por mês.
///
/// **Por que barra horizontal e não coluna.** A tela é estreita e o
/// rótulo é "novembro de 2026": em colunas verticais o texto do eixo
/// viraria 45° ou abreviação. Na horizontal o mês é lido inteiro, e o
/// valor fica como rótulo direto ao lado da barra — o que dispensa eixo,
/// grade e tooltip, porque o número já está escrito.
///
/// É **uma série só** (custo perdido), então não há legenda: o título
/// diz o que a barra mede. A margem perdida aparece como texto
/// secundário, e não como uma segunda barra, justamente pra não virar um
/// gráfico de dois eixos — duas escalas no mesmo desenho é o erro mais
/// comum em painel.
class BarrasPerdas extends StatelessWidget {
  const BarrasPerdas({super.key, required this.perdas});

  final List<PerdaMensal> perdas;

  @override
  Widget build(BuildContext context) {
    final cores = Theme.of(context).colorScheme;
    final textos = Theme.of(context).textTheme;

    // Escala pelo maior mês. Sem isso, um mês ruim achata todos os outros
    // e o gráfico deixa de mostrar variação.
    final maximo = perdas.fold<double>(
      0,
      (m, p) => p.valorCusto > m ? p.valorCusto : m,
    );
    if (maximo <= 0) return const SizedBox.shrink();

    // Série única: uma cor só, aplicada igual em todas as barras. O
    // vermelho aqui é o estado ("perda"), não identidade de série — e
    // vem sempre acompanhado de texto, nunca sozinho. Vem do tema
    // porque no escuro o vermelho fechado some contra o fundo.
    final corBarra = context.estados.vencido.conteudo;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Perdido por vencimento', style: textos.titleSmall),
            const SizedBox(height: 2),
            Text(
              'Valor de custo, por mês',
              style: textos.bodySmall?.copyWith(color: cores.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            ...perdas.reversed.map(
              (p) => _Linha(
                perda: p,
                fracao: p.valorCusto / maximo,
                cor: corBarra,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Cada barra é o que foi registrado como perda naquele mês. '
              'Produto vendido não entra.',
              style: textos.bodySmall?.copyWith(color: cores.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _Linha extends StatelessWidget {
  const _Linha({required this.perda, required this.fracao, required this.cor});

  final PerdaMensal perda;
  final double fracao;
  final Color cor;

  @override
  Widget build(BuildContext context) {
    final cores = Theme.of(context).colorScheme;
    final textos = Theme.of(context).textTheme;

    return Padding(
      // 2px de respiro entre barras, pra elas não se encostarem
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  perda.rotulo,
                  // Texto usa a cor de texto do tema, nunca a cor da
                  // série — a barra ao lado é que carrega a identidade.
                  style: textos.bodyMedium,
                ),
              ),
              Text(
                moeda(perda.valorCusto),
                style: textos.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          // Marca fina, ponta arredondada, ancorada na esquerda.
          LayoutBuilder(
            builder: (_, restricoes) => Container(
              height: 10,
              width: (restricoes.maxWidth * fracao).clamp(4.0, double.infinity),
              decoration: BoxDecoration(
                color: cor,
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${quantidade(perda.quantidade)} un em ${perda.lotes} lote(s)'
            '${perda.margemPerdida > 0 ? ' · ${moeda(perda.margemPerdida)} de margem' : ''}',
            style: textos.bodySmall?.copyWith(color: cores.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
