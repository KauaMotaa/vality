import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vality_app/theme/cores_estado.dart';
import 'package:vality_app/theme/tema.dart';

/// Contraste entre duas cores, pela fórmula do WCAG.
///
/// Está aqui no teste de propósito: o app não precisa calcular isso em
/// tempo de execução, mas precisa garantir que ninguém escolha um tom
/// bonito e ilegível. O mínimo do WCAG para texto normal é 4,5:1.
double contraste(Color frente, Color fundo) {
  double canal(double c) {
    final v = c;
    return v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4) as double;
  }

  double luminancia(Color c) =>
      0.2126 * canal(c.r) + 0.7152 * canal(c.g) + 0.0722 * canal(c.b);

  final a = luminancia(frente);
  final b = luminancia(fundo);
  final claro = math.max(a, b);
  final escuro = math.min(a, b);
  return (claro + 0.05) / (escuro + 0.05);
}

void main() {
  group('cores de estado', () {
    final temas = {
      'claro': CoresDeEstado.claro,
      'escuro': CoresDeEstado.escuro,
    };

    for (final entrada in temas.entries) {
      final nome = entrada.key;
      final cores = entrada.value;

      final pares = {
        'vencido': cores.vencido,
        'urgente': cores.urgente,
        'atencao': cores.atencao,
        'tranquilo': cores.tranquilo,
        'positivo': cores.positivo,
        'neutro': cores.neutro,
      };

      pares.forEach((rotulo, par) {
        test('$nome · $rotulo tem contraste suficiente', () {
          // Esta é a razão de o modo escuro não poder ser o claro
          // invertido: `red.shade700` sobre preto dá menos de 3:1.
          final razao = contraste(par.conteudo, par.fundo);
          expect(
            razao,
            greaterThanOrEqualTo(4.5),
            reason: '$nome/$rotulo: contraste de '
                '${razao.toStringAsFixed(2)}:1 — o mínimo legível é 4.5:1',
          );
        });
      });

      test('$nome · cada estado tem a sua cor', () {
        // Se dois estados caírem na mesma cor, a tarja do cartão deixa
        // de informar.
        final conteudos = {
          cores.vencido.conteudo,
          cores.urgente.conteudo,
          cores.atencao.conteudo,
          cores.tranquilo.conteudo,
          cores.neutro.conteudo,
        };
        expect(conteudos.length, 5);
      });
    }

    test('a régua de urgência é uma só', () {
      const c = CoresDeEstado.claro;
      expect(c.paraDias(-1), c.vencido);
      expect(c.paraDias(0), c.urgente);
      expect(c.paraDias(7), c.urgente);
      expect(c.paraDias(8), c.atencao);
      expect(c.paraDias(14), c.atencao);
      expect(c.paraDias(15), c.tranquilo);
    });

    test('a janela acompanha a do servidor', () {
      // Com janela de 30 dias, o dia 20 ainda é "atenção", não
      // "tranquilo" — senão a tela discordaria do e-mail.
      const c = CoresDeEstado.claro;
      expect(c.paraDias(20, janelaDias: 30), c.atencao);
      expect(c.paraDias(31, janelaDias: 30), c.tranquilo);
    });

    test('vencido e urgente têm ícones diferentes', () {
      // Cor nunca vai sozinha: o ícone é o segundo sinal.
      expect(
        CoresDeEstado.iconeParaDias(-1),
        isNot(CoresDeEstado.iconeParaDias(3)),
      );
      expect(
        CoresDeEstado.iconeParaDias(3),
        isNot(CoresDeEstado.iconeParaDias(30)),
      );
    });

    test('lerp não quebra na troca de tema', () {
      final meio = CoresDeEstado.claro.lerp(CoresDeEstado.escuro, 0.5);
      expect(meio, isA<CoresDeEstado>());
      expect(meio.vencido.fundo, isNot(CoresDeEstado.claro.vencido.fundo));
    });
  });

  group('tema', () {
    test('claro e escuro trazem a extensão de estados', () {
      // Sem isto, `context.estados` cairia no fallback claro e o modo
      // escuro ficaria com as cores erradas sem ninguém notar.
      expect(Tema.claro().extension<CoresDeEstado>(), CoresDeEstado.claro);
      expect(Tema.escuro().extension<CoresDeEstado>(), CoresDeEstado.escuro);
    });

    test('o escuro é mesmo escuro', () {
      expect(Tema.escuro().colorScheme.brightness, Brightness.dark);
      expect(Tema.claro().colorScheme.brightness, Brightness.light);
    });

    test('texto principal tem contraste sobre a superfície', () {
      for (final tema in [Tema.claro(), Tema.escuro()]) {
        final c = tema.colorScheme;
        expect(contraste(c.onSurface, c.surface), greaterThanOrEqualTo(4.5));
        expect(
          contraste(c.onSurfaceVariant, c.surface),
          greaterThanOrEqualTo(4.5),
          reason: 'onSurfaceVariant é o texto secundário de todas as telas',
        );
      }
    });

    test('o padrão dos campos vem do tema', () {
      // Cada TextFormField do app repetia `border: OutlineInputBorder()`.
      expect(Tema.claro().inputDecorationTheme.border, isNotNull);
      expect(Tema.claro().inputDecorationTheme.filled, isTrue);
    });

    test('botão tem alvo de toque grande o bastante', () {
      // 48px: a mão que usa isto está segurando mercadoria.
      final estilo = Tema.claro().filledButtonTheme.style;
      final tamanho = estilo?.minimumSize?.resolve({});
      expect(tamanho?.height, greaterThanOrEqualTo(48));
    });
  });
}
