import 'package:flutter_test/flutter_test.dart';
import 'package:vality_app/models/lote.dart';
import 'package:vality_app/services/notificacao_service.dart';

Lote lote({
  required int id,
  required DateTime validade,
  String nome = 'Leite',
  double qtd = 2,
  String unidade = 'un',
}) =>
    Lote(
      id: id,
      produtoId: id,
      quantidadeAtual: qtd,
      dataValidade: validade,
      produtoNome: nome,
      unidadeMedida: unidade,
    );

void main() {
  group('montarCorpoAviso', () {
    test('escreve na perspectiva do dia em que o aviso vai tocar', () {
      // Este é o bug que mais enganava: o texto era montado com "hoje"
      // da hora do agendamento. Um aviso agendado pra daqui a 5 dias
      // chegava dizendo "vence em 6 dias" quando, naquele dia, o
      // produto vencia em 1.
      final diaDoAviso = DateTime(2026, 12, 10);
      final corpo = montarComDia(diaDoAviso, [
        lote(id: 1, validade: DateTime(2026, 12, 11)),
      ]);

      expect(corpo, contains('vence amanhã'));
      expect(corpo, isNot(contains('vence em')));
    });

    test('produto que vence no próprio dia do aviso diz "hoje"', () {
      final dia = DateTime(2026, 12, 10);
      final corpo = montarComDia(dia, [
        lote(id: 1, validade: DateTime(2026, 12, 10)),
      ]);
      expect(corpo, contains('vence hoje'));
    });

    test('produto já vencido aparece como vencido', () {
      final dia = DateTime(2026, 12, 10);
      final corpo = montarComDia(dia, [
        lote(id: 1, validade: DateTime(2026, 12, 8)),
      ]);
      expect(corpo, contains('venceu há 2 dia(s)'));
    });

    test('corta em 6 itens e diz quantos sobraram', () {
      // Notificação do Android tem limite de altura: uma lista de 30
      // itens é cortada pelo sistema no meio de uma linha.
      final dia = DateTime(2026, 12, 10);
      final lotes = List.generate(
        10,
        (i) => lote(
          id: i,
          validade: DateTime(2026, 12, 12),
          nome: 'Produto $i',
        ),
      );

      final corpo = montarComDia(dia, lotes);
      final linhas = corpo.split('\n');

      expect(linhas.length, 7);
      expect(linhas.last, '… e mais 4.');
    });

    test('mostra a quantidade com a unidade do produto', () {
      final corpo = montarComDia(DateTime(2026, 12, 10), [
        lote(
          id: 1,
          validade: DateTime(2026, 12, 12),
          nome: 'Queijo',
          qtd: 1.5,
          unidade: 'kg',
        ),
      ]);
      expect(corpo, contains('Queijo (1,5 kg)'));
    });
  });

  group('idDoDia', () {
    test('dias diferentes têm ids diferentes', () {
      // Ids iguais fazem o Android sobrescrever o aviso: só o último
      // dia agendado chegaria a tocar.
      final ids = <int>{};
      var dia = DateTime(2026, 1, 1);
      for (var i = 0; i < 400; i++) {
        ids.add(NotificacaoService.idDoDia(dia));
        dia = dia.add(const Duration(days: 1));
      }
      expect(ids.length, 400);
    });

    test('a hora do dia não muda o id', () {
      expect(
        NotificacaoService.idDoDia(DateTime(2026, 5, 3, 7, 30)),
        NotificacaoService.idDoDia(DateTime(2026, 5, 3, 23, 59)),
      );
    });

    test('ids consecutivos crescem de 1 em 1', () {
      expect(
        NotificacaoService.idDoDia(DateTime(2026, 5, 4)) -
            NotificacaoService.idDoDia(DateTime(2026, 5, 3)),
        1,
      );
    });
  });

  group('soData', () {
    test('zera a hora', () {
      final d = NotificacaoService.soData(DateTime(2026, 7, 9, 22, 15, 3));
      expect(d, DateTime(2026, 7, 9));
    });
  });
}

/// Atalho só pra deixar os testes legíveis.
String montarComDia(DateTime dia, List<Lote> lotes) =>
    NotificacaoService.montarCorpoAviso(dia, lotes);
