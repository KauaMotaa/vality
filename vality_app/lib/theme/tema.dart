import 'package:flutter/material.dart';

import 'cores_estado.dart';

/// O tema do Vality, num lugar só.
///
/// Antes cada tela escolhia a sua cor na hora — havia quatro cinzas
/// diferentes pra "texto secundário" e quatro vermelhos pra "cuidado".
/// Fora o visual desencontrado, isso impedia o modo escuro: cor fixa
/// ignora o tema, então um `Colors.grey.shade700` sobre fundo preto
/// some.
///
/// Aqui também ficam os estilos de componente (cartão, campo, botão,
/// aviso). Cada `TextFormField` do app repetia
/// `border: OutlineInputBorder()`; agora o padrão vem do tema e o campo
/// só diz o que tem de diferente.
abstract final class Tema {
  /// Verde-azulado: a cor que o app já tinha, mantida de propósito —
  /// as pessoas da loja usam isto todo dia e reconhecem o app pela cor.
  static const Color _semente = Color(0xFF00796B);

  static ThemeData claro() => _montar(Brightness.light);

  static ThemeData escuro() => _montar(Brightness.dark);

  static ThemeData _montar(Brightness brilho) {
    final escuro = brilho == Brightness.dark;
    final cores = ColorScheme.fromSeed(
      seedColor: _semente,
      brightness: brilho,
    );

    final base = ThemeData(colorScheme: cores, useMaterial3: true);

    return base.copyWith(
      scaffoldBackgroundColor: cores.surface,

      extensions: [escuro ? CoresDeEstado.escuro : CoresDeEstado.claro],

      // Nada de mexer no tamanho da fonte aqui.
      //
      // A primeira versão fazia `textTheme.apply(fontSizeDelta: 0.5)`
      // pra deixar o texto um respiro maior — quem usa isto está em pé,
      // com o celular longe do rosto. Só que `apply` com delta estoura
      // num `assert` quando algum estilo do tema base não tem
      // `fontSize` definido, e o app nem abria em modo debug.
      //
      // Meio ponto não valia o risco. Quem precisa de letra maior tem o
      // ajuste do próprio Android, que o app respeita por não forçar
      // escala nenhuma — melhor que um tamanho fixo escolhido aqui.

      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: cores.surface,
        foregroundColor: cores.onSurface,
        surfaceTintColor: cores.surfaceTint,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: cores.onSurface,
        ),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: cores.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: cores.outlineVariant),
        ),
      ),

      // Contorno em vez de sombra: numa lista longa, uma sombra por
      // cartão vira sujeira. O contorno separa sem pesar.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cores.surfaceContainerHighest.withValues(alpha: 0.4),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: cores.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: cores.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: cores.primary, width: 2),
        ),
        helperMaxLines: 3,
        errorMaxLines: 3,
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),

      // 44px de altura mínima nos botões: é o alvo de toque que o
      // Material recomenda, e aqui conta dobrado — muita gente usa o
      // app com a mão ocupada segurando a mercadoria.
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        insetPadding: const EdgeInsets.all(12),
      ),

      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
      ),

      chipTheme: ChipThemeData(
        side: BorderSide(color: cores.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        labelStyle: base.textTheme.labelMedium,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      ),

      dividerTheme: DividerThemeData(
        color: cores.outlineVariant,
        space: 1,
        thickness: 1,
      ),

      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cores.surfaceContainer,
        indicatorColor: cores.secondaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: cores.primary,
      ),
    );
  }
}
