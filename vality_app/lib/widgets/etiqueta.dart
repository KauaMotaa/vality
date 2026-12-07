import 'package:flutter/material.dart';

import '../theme/cores_estado.dart';

/// Etiqueta pequena com ícone e texto — "3 sem validade", "No catálogo".
///
/// Estava copiada em duas telas, com nomes diferentes (`_chip` e
/// `_etiqueta`) e tamanhos de fonte diferentes. Era o mesmo desenho, e
/// qualquer ajuste precisava ser feito duas vezes.
///
/// O ícone não é enfeite: a etiqueta é um estado, e estado sinalizado só
/// por cor não chega em quem não distingue as cores.
class Etiqueta extends StatelessWidget {
  const Etiqueta({
    super.key,
    required this.texto,
    required this.icone,
    this.estado,
  });

  final String texto;
  final IconData icone;

  /// Sem cor definida, fica neutra — o caso de informação que não é
  /// estado, como a data de emissão da nota.
  final ParDeCor? estado;

  @override
  Widget build(BuildContext context) {
    final cor = estado ?? context.estados.neutro;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cor.fundo,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cor.borda),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icone, size: 13, color: cor.conteudo),
          const SizedBox(width: 4),
          Text(
            texto,
            style: context.textos.labelSmall?.copyWith(color: cor.conteudo),
          ),
        ],
      ),
    );
  }
}
