import 'package:flutter/material.dart';

/// Um estado tem duas cores: o fundo em que ele se apoia e o texto que
/// vai por cima. Separadas, elas se desencontram — foi assim que
/// apareceu texto cinza-escuro sobre fundo laranja no painel.
@immutable
class ParDeCor {
  const ParDeCor({
    required this.fundo,
    required this.conteudo,
    required this.borda,
  });

  /// Fundo do cartão/chip.
  final Color fundo;

  /// Texto e ícone por cima do fundo. Também serve de cor forte para um
  /// número em destaque sobre a superfície normal da tela.
  final Color conteudo;

  /// Contorno, pra o cartão não depender só do preenchimento.
  final Color borda;
}

/// As cores que significam alguma coisa no Vality.
///
/// **Por que isto existe.** As telas decidiam a cor na hora:
/// `dias < 0 ? Colors.red : dias <= 7 ? Colors.deepOrange : Colors.green`,
/// repetido em quatro arquivos, cada um com um tom diferente de
/// vermelho. Quando o modo escuro entrou, nenhum deles tinha contraste
/// — `red.shade700` sobre fundo preto é ilegível.
///
/// Agora o significado mora aqui, e cada tema (claro e escuro) escolhe
/// os tons que funcionam nele. A tela pede "a cor de vencido", não um
/// vermelho.
///
/// **Cor nunca aparece sozinha.** Todo lugar que usa estas cores
/// também mostra ícone e texto — quem não distingue vermelho de verde é
/// cerca de 8% dos homens, e a lista de validade é lida às pressas, de
/// longe, sob luz fluorescente.
@immutable
class CoresDeEstado extends ThemeExtension<CoresDeEstado> {
  const CoresDeEstado({
    required this.vencido,
    required this.urgente,
    required this.atencao,
    required this.tranquilo,
    required this.positivo,
    required this.neutro,
  });

  /// Passou da validade. Dinheiro já perdido.
  final ParDeCor vencido;

  /// Vence em até 7 dias. Ainda dá pra vender, mas tem que ser hoje.
  final ParDeCor urgente;

  /// Dentro da janela de alerta. Dá tempo de promover.
  final ParDeCor atencao;

  /// Longe de vencer.
  final ParDeCor tranquilo;

  /// Confirmação, dinheiro que entrou, item já lançado.
  final ParDeCor positivo;

  /// Desligado, zerado, sem informação.
  final ParDeCor neutro;

  /// A cor do lote a partir dos dias que faltam.
  ///
  /// `janelaDias` é a mesma janela que o servidor usa pra montar o
  /// alerta (14 por padrão), pra tela e e-mail não discordarem.
  ParDeCor paraDias(int dias, {int janelaDias = 14}) {
    if (dias < 0) return vencido;
    if (dias <= 7) return urgente;
    if (dias <= janelaDias) return atencao;
    return tranquilo;
  }

  /// O ícone que acompanha a cor. Nunca mande a cor sem ele.
  static IconData iconeParaDias(int dias) {
    if (dias < 0) return Icons.dangerous_outlined;
    if (dias <= 7) return Icons.warning_amber_rounded;
    return Icons.schedule;
  }

  static const CoresDeEstado claro = CoresDeEstado(
    vencido: ParDeCor(
      fundo: Color(0xFFFDECEA),
      conteudo: Color(0xFFB3261E),
      borda: Color(0xFFF4C7C3),
    ),
    urgente: ParDeCor(
      fundo: Color(0xFFFFF0E2),
      conteudo: Color(0xFF9A4A06),
      borda: Color(0xFFFAD2AE),
    ),
    atencao: ParDeCor(
      fundo: Color(0xFFFFF8E1),
      conteudo: Color(0xFF7A5900),
      borda: Color(0xFFF2E0A8),
    ),
    tranquilo: ParDeCor(
      fundo: Color(0xFFE8F5E9),
      conteudo: Color(0xFF1E6B33),
      borda: Color(0xFFC3E6C6),
    ),
    positivo: ParDeCor(
      fundo: Color(0xFFE8F5E9),
      conteudo: Color(0xFF1E6B33),
      borda: Color(0xFFC3E6C6),
    ),
    neutro: ParDeCor(
      fundo: Color(0xFFF1F3F3),
      conteudo: Color(0xFF5B6B66),
      borda: Color(0xFFDDE4E2),
    ),
  );

  /// O escuro **não** é o claro invertido.
  ///
  /// Fundo escuro faz cor saturada vibrar e cansar a vista, então o
  /// conteúdo fica claro e dessaturado, e o fundo é um tom profundo do
  /// mesmo matiz — não o mesmo `fundo` do tema claro escurecido, que
  /// vira cinza-sujo.
  static const CoresDeEstado escuro = CoresDeEstado(
    vencido: ParDeCor(
      fundo: Color(0xFF3B1F1D),
      conteudo: Color(0xFFFFB4AB),
      borda: Color(0xFF5E2F2B),
    ),
    urgente: ParDeCor(
      fundo: Color(0xFF3A2716),
      conteudo: Color(0xFFFFCC9B),
      borda: Color(0xFF5C3D22),
    ),
    atencao: ParDeCor(
      fundo: Color(0xFF332C14),
      conteudo: Color(0xFFEBD28A),
      borda: Color(0xFF4F451F),
    ),
    tranquilo: ParDeCor(
      fundo: Color(0xFF17301C),
      conteudo: Color(0xFF9BD9A6),
      borda: Color(0xFF26492E),
    ),
    positivo: ParDeCor(
      fundo: Color(0xFF17301C),
      conteudo: Color(0xFF9BD9A6),
      borda: Color(0xFF26492E),
    ),
    neutro: ParDeCor(
      fundo: Color(0xFF23292B),
      conteudo: Color(0xFFB4C0BC),
      borda: Color(0xFF39413F),
    ),
  );

  @override
  CoresDeEstado copyWith({
    ParDeCor? vencido,
    ParDeCor? urgente,
    ParDeCor? atencao,
    ParDeCor? tranquilo,
    ParDeCor? positivo,
    ParDeCor? neutro,
  }) {
    return CoresDeEstado(
      vencido: vencido ?? this.vencido,
      urgente: urgente ?? this.urgente,
      atencao: atencao ?? this.atencao,
      tranquilo: tranquilo ?? this.tranquilo,
      positivo: positivo ?? this.positivo,
      neutro: neutro ?? this.neutro,
    );
  }

  /// Sem isto, trocar de tema piscaria em vez de transicionar.
  @override
  CoresDeEstado lerp(ThemeExtension<CoresDeEstado>? outro, double t) {
    if (outro is! CoresDeEstado) return this;
    ParDeCor mistura(ParDeCor a, ParDeCor b) => ParDeCor(
          fundo: Color.lerp(a.fundo, b.fundo, t)!,
          conteudo: Color.lerp(a.conteudo, b.conteudo, t)!,
          borda: Color.lerp(a.borda, b.borda, t)!,
        );
    return CoresDeEstado(
      vencido: mistura(vencido, outro.vencido),
      urgente: mistura(urgente, outro.urgente),
      atencao: mistura(atencao, outro.atencao),
      tranquilo: mistura(tranquilo, outro.tranquilo),
      positivo: mistura(positivo, outro.positivo),
      neutro: mistura(neutro, outro.neutro),
    );
  }
}

/// Pares tirados do próprio `ColorScheme`, pro que não é estado de
/// validade: destaque da marca e uma segunda voz pra distinguir duas
/// coisas sem inventar cor nova.
extension ParesDoEsquema on ColorScheme {
  ParDeCor get destaque => ParDeCor(
        fundo: primaryContainer,
        conteudo: onPrimaryContainer,
        borda: outlineVariant,
      );

  ParDeCor get alternativo => ParDeCor(
        fundo: tertiaryContainer,
        conteudo: onTertiaryContainer,
        borda: outlineVariant,
      );
}

/// Atalho: `context.estados.vencido` em vez de
/// `Theme.of(context).extension<CoresDeEstado>()!`.
extension CoresDeEstadoDoContexto on BuildContext {
  CoresDeEstado get estados =>
      Theme.of(this).extension<CoresDeEstado>() ?? CoresDeEstado.claro;

  ColorScheme get cores => Theme.of(this).colorScheme;

  TextTheme get textos => Theme.of(this).textTheme;
}
