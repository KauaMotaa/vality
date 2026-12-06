import 'package:flutter_test/flutter_test.dart';
import 'package:vality_app/utils/formato.dart';

void main() {
  group('paraDouble', () {
    test('aceita a string que o backend manda', () {
      // O backend serializa Decimal como string justamente pra não
      // perder precisão no JSON. Se este teste quebrar, todo valor em
      // dinheiro do app vira zero.
      expect(paraDouble('1.500'), 1.5);
      expect(paraDouble('0.001'), 0.001);
      expect(paraDouble('12.34'), 12.34);
    });

    test('aceita número também, pra sobreviver a troca de serialização', () {
      expect(paraDouble(7), 7.0);
      expect(paraDouble(7.5), 7.5);
    });

    test('devolve null pro que não é número', () {
      expect(paraDouble(null), isNull);
      expect(paraDouble(''), isNull);
      expect(paraDouble('abc'), isNull);
    });

    test('paraDoubleOuZero nunca devolve null', () {
      expect(paraDoubleOuZero(null), 0);
      expect(paraDoubleOuZero('abc'), 0);
      expect(paraDoubleOuZero('2.5'), 2.5);
    });
  });

  group('moeda', () {
    test('usa vírgula decimal e ponto de milhar', () {
      expect(moeda(1234.5), r'R$ 1.234,50');
      expect(moeda(0), r'R$ 0,00');
      expect(moeda(7), r'R$ 7,00');
    });

    test('milhão tem os dois separadores', () {
      expect(moeda(1234567.89), r'R$ 1.234.567,89');
    });

    test('null vira traço, não "R\$ null"', () {
      expect(moeda(null), '—');
    });
  });

  group('quantidade', () {
    test('inteiro não aparece com casas decimais', () {
      // "12,000 un" numa prateleira de mercado é ruído.
      expect(quantidade(12), '12');
      expect(quantidade(12.0), '12');
    });

    test('decimal mantém só o que importa', () {
      expect(quantidade(1.5), '1,5');
      expect(quantidade(0.25), '0,25');
    });

    test('com unidade', () {
      expect(quantidadeComUnidade(1.5, 'kg'), '1,5 kg');
      expect(quantidadeComUnidade(3, 'un'), '3 un');
    });
  });

  group('datas', () {
    test('dataBr é dia/mês/ano', () {
      expect(dataBr(DateTime(2026, 1, 5)), '05/01/2026');
    });

    test('dataIso é o que o backend espera', () {
      expect(dataIso(DateTime(2026, 1, 5)), '2026-01-05');
    });

    test('mesAno escreve o mês por extenso', () {
      expect(mesAno(2026, 11), 'novembro de 2026');
      expect(mesAno(2026, 3), 'março de 2026');
    });
  });

  group('situacaoValidade', () {
    test('separa vencido, hoje, amanhã e futuro', () {
      expect(situacaoValidade(-3), 'Venceu há 3 dia(s)');
      expect(situacaoValidade(0), 'Vence hoje');
      expect(situacaoValidade(1), 'Vence amanhã');
      expect(situacaoValidade(5), contains('5'));
    });

    test('o texto nunca sai vazio', () {
      for (var d = -40; d <= 400; d++) {
        expect(situacaoValidade(d), isNotEmpty, reason: 'dias = $d');
      }
    });
  });
}
