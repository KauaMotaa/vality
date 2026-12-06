import 'package:flutter_test/flutter_test.dart';
import 'package:vality_app/config/api_config.dart';
import 'package:vality_app/models/lote.dart';
import 'package:vality_app/models/nota_entrada.dart';
import 'package:vality_app/models/produto.dart';

void main() {
  group('ApiConfig.normalizar', () {
    test('põe http:// quando falta', () {
      // "No host specified in URI" era o erro real que isso causava.
      expect(ApiConfig.normalizar('192.168.0.10:8000'),
          'http://192.168.0.10:8000');
    });

    test('põe a porta 8000 quando falta', () {
      expect(ApiConfig.normalizar('192.168.0.10'), 'http://192.168.0.10:8000');
      expect(
        ApiConfig.normalizar('http://192.168.0.10'),
        'http://192.168.0.10:8000',
      );
    });

    test('tira a barra do fim', () {
      expect(
        ApiConfig.normalizar('http://192.168.0.10:8000///'),
        'http://192.168.0.10:8000',
      );
    });

    test('respeita a porta e o esquema que a pessoa digitou', () {
      expect(
        ApiConfig.normalizar('https://loja.exemplo.com:9000'),
        'https://loja.exemplo.com:9000',
      );
    });

    test('vazio cai no padrão', () {
      expect(ApiConfig.normalizar('   '), ApiConfig.padrao);
    });
  });

  group('Lote', () {
    test('usa os dias que o servidor mandou, não o relógio do celular', () {
      // O celular pode estar com a data errada — já aconteceu de um
      // aparelho da loja voltar pra 2015 depois de ficar sem bateria.
      final l = Lote.fromJson({
        'id': 1,
        'produto_id': 2,
        'quantidade_atual': '3.000',
        'data_validade': '2026-12-20',
        'dias_para_vencer': 4,
      });
      expect(l.diasParaVencer, 4);
      expect(l.vencido, isFalse);
    });

    test('sem o número do servidor, calcula local', () {
      final amanha = DateTime.now().add(const Duration(days: 1));
      final l = Lote(
        id: 1,
        produtoId: 1,
        quantidadeAtual: 1,
        dataValidade: DateTime(amanha.year, amanha.month, amanha.day),
      );
      expect(l.diasParaVencer, 1);
    });

    test('quantidade decimal sobrevive ao JSON', () {
      final l = Lote.fromJson({
        'id': 1,
        'produto_id': 2,
        'quantidade_atual': '1.500',
        'data_validade': '2026-12-20',
      });
      expect(l.quantidadeAtual, 1.5);
    });

    test('margem é venda menos custo, multiplicado pela quantidade', () {
      final l = Lote(
        id: 1,
        produtoId: 1,
        quantidadeAtual: 4,
        dataValidade: DateTime(2026, 12, 20),
        precoCusto: 2.5,
        precoVenda: 4,
      );
      expect(l.valorCusto, 10);
      expect(l.valorVenda, 16);
      expect(l.margem, 6);
    });

    test('lote sem preço não inventa valor', () {
      final l = Lote(
        id: 1,
        produtoId: 1,
        quantidadeAtual: 4,
        dataValidade: DateTime(2026, 12, 20),
      );
      expect(l.valorCusto, 0);
      expect(l.margem, 0);
    });

    test('nome cai num placeholder em vez de "null"', () {
      final l = Lote(
        id: 1,
        produtoId: 9,
        quantidadeAtual: 1,
        dataValidade: DateTime(2026, 12, 20),
      );
      expect(l.nomeOuPlaceholder, 'Produto #9');
    });
  });

  group('Produto', () {
    test('compara por id, pro dropdown não piscar', () {
      // Depois de recarregar a lista, o item selecionado é outro objeto
      // com o mesmo id; sem isto o Flutter perde a seleção.
      const a = Produto(
        id: 7,
        nome: 'Leite',
        unidadeMedida: 'un',
        estoqueMinimo: 0,
        ativo: true,
      );
      const b = Produto(
        id: 7,
        nome: 'Leite integral',
        unidadeMedida: 'un',
        estoqueMinimo: 5,
        ativo: true,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('estoque mínimo é decimal', () {
      final p = Produto.fromJson({
        'id': 1,
        'nome': 'Queijo',
        'unidade_medida': 'kg',
        'estoque_minimo': '2.500',
        'ativo': true,
      });
      expect(p.estoqueMinimo, 2.5);
    });
  });

  group('PerdaMensal', () {
    test('margem perdida é maior que o custo perdido', () {
      final p = PerdaMensal.fromJson({
        'ano': 2026,
        'mes': 11,
        'valor_custo': '40.00',
        'valor_venda': '70.00',
        'quantidade': '10.000',
        'lotes': 3,
      });
      expect(p.margemPerdida, 30);
      expect(p.rotulo, 'novembro de 2026');
    });
  });

  group('NotaEntrada', () {
    Map<String, dynamic> itemJson({
      required int id,
      int? produtoId,
      int? loteId,
      String? validade,
      bool ignorado = false,
    }) =>
        {
          'id': id,
          'descricao': 'Item $id',
          'codigo_barras': '789$id',
          'codigo_fornecedor': 'F$id',
          'unidade': 'un',
          'quantidade': '2.000',
          'valor_unitario': '3.00',
          'produto_id': produtoId,
          'produto_nome': produtoId == null ? null : 'Produto $produtoId',
          'data_validade': validade,
          'preco_venda': null,
          'ignorado': ignorado,
          'lote_id': loteId,
        };

    NotaEntrada nota(List<Map<String, dynamic>> itens) => NotaEntrada.fromJson({
          'id': 1,
          'chave': '1' * 44,
          'numero': '123',
          'serie': '1',
          'fornecedor': 'Distribuidora X',
          'fornecedor_cnpj': '12345678000199',
          'data_emissao': '2026-12-01',
          'valor_total': '100.00',
          'importada_em': '2026-12-01T10:00:00Z',
          'confirmada_em': null,
          'itens': itens,
        });

    test('item sem validade e o que trava a nota', () {
      // A validade e o unico dado que a NF-e nao traz. Enquanto falta,
      // o item nao pode virar lote.
      final n = nota([itemJson(id: 1, produtoId: 5)]);
      expect(n.itens.first.prontoParaLancar, isFalse);
      expect(n.itens.first.precisaDeAtencao, isTrue);
      expect(n.pendentes.length, 1);
      expect(n.prontaParaConfirmar, isFalse);
    });

    test('item com produto e validade esta pronto', () {
      final n = nota([
        itemJson(id: 1, produtoId: 5, validade: '2026-12-30'),
      ]);
      expect(n.itens.first.prontoParaLancar, isTrue);
      expect(n.pendentes, isEmpty);
      expect(n.prontaParaConfirmar, isTrue);
    });

    test('produto novo tambem pode ser lancado, com validade', () {
      // EAN que nao existe no catalogo nao e impedimento: o backend
      // cadastra o produto na confirmacao.
      final n = nota([itemJson(id: 1, validade: '2026-12-30')]);
      expect(n.itens.first.reconhecido, isFalse);
      expect(n.itens.first.prontoParaLancar, isTrue);
      expect(n.prontaParaConfirmar, isTrue);
    });

    test('item ignorado sai da conta dos dois lados', () {
      final n = nota([
        itemJson(id: 1, produtoId: 5, ignorado: true),
      ]);
      expect(n.pendentes, isEmpty);
      expect(n.prontaParaConfirmar, isFalse);
    });

    test('item ja lancado conta em lancados, nao em pendentes', () {
      final n = nota([
        itemJson(id: 1, produtoId: 5, loteId: 42, validade: '2026-12-30'),
      ]);
      expect(n.lancados.length, 1);
      expect(n.pendentes, isEmpty);
      expect(n.itens.first.lancado, isTrue);
      expect(n.itens.first.prontoParaLancar, isFalse);
    });

    test('nome exibido prefere o do catalogo ao da nota', () {
      final n = nota([itemJson(id: 1, produtoId: 5)]);
      expect(n.itens.first.nomeExibido, 'Produto 5');

      final sem = nota([itemJson(id: 2)]);
      expect(sem.itens.first.nomeExibido, 'Item 2');
    });

    test('valor total do item e quantidade vezes unitario', () {
      final n = nota([itemJson(id: 1)]);
      expect(n.itens.first.valorTotal, 6);
      expect(n.itens.first.quantidadeFormatada, '2 un');
    });
  });

  group('ResultadoConfirmacao', () {
    test('avisa quando a nota continua aberta', () {
      final r = ResultadoConfirmacao.fromJson({
        'nota_id': 1,
        'lotes_criados': 3,
        'produtos_criados': 1,
        'itens_ignorados': 0,
        'itens_sem_validade': 2,
      });
      expect(r.resumo, contains('3 lote(s)'));
      expect(r.resumo, contains('nota continua aberta'));
    });

    test('nada a lancar nao vira texto vazio', () {
      final r = ResultadoConfirmacao.fromJson({
        'nota_id': 1,
        'lotes_criados': 0,
        'produtos_criados': 0,
        'itens_ignorados': 0,
        'itens_sem_validade': 0,
      });
      expect(r.resumo, 'Nada a lançar.');
    });
  });
}
