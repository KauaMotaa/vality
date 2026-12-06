import '../utils/formato.dart';

/// Espelha o schema ProdutoRead do backend FastAPI.
class Produto {
  final int id;
  final String nome;
  final String? codigoBarras;
  final String? categoria;
  final String unidadeMedida;

  /// Decimal: o mínimo de um produto vendido a granel pode ser 2,5 kg.
  final double estoqueMinimo;
  final bool ativo;

  const Produto({
    required this.id,
    required this.nome,
    this.codigoBarras,
    this.categoria,
    required this.unidadeMedida,
    required this.estoqueMinimo,
    required this.ativo,
  });

  factory Produto.fromJson(Map<String, dynamic> json) {
    return Produto(
      id: json['id'] as int,
      nome: json['nome'] as String,
      codigoBarras: json['codigo_barras'] as String?,
      categoria: json['categoria'] as String?,
      unidadeMedida: json['unidade_medida'] as String? ?? 'un',
      estoqueMinimo: paraDoubleOuZero(json['estoque_minimo']),
      ativo: json['ativo'] as bool? ?? true,
    );
  }

  /// Usado pelo dropdown de produto: sem isso o Flutter compara por
  /// identidade e o item selecionado "pisca" depois de recarregar a
  /// lista, porque é outro objeto com o mesmo id.
  @override
  bool operator ==(Object other) => other is Produto && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Produto abaixo do estoque mínimo (`GET /alertas/ruptura`).
class ProdutoEmRuptura {
  final int produtoId;
  final String produtoNome;
  final String unidadeMedida;
  final double estoqueAtual;
  final double estoqueMinimo;

  const ProdutoEmRuptura({
    required this.produtoId,
    required this.produtoNome,
    required this.unidadeMedida,
    required this.estoqueAtual,
    required this.estoqueMinimo,
  });

  factory ProdutoEmRuptura.fromJson(Map<String, dynamic> json) {
    return ProdutoEmRuptura(
      produtoId: json['produto_id'] as int,
      produtoNome: json['produto_nome'] as String,
      unidadeMedida: json['unidade_medida'] as String? ?? 'un',
      estoqueAtual: paraDoubleOuZero(json['estoque_atual']),
      estoqueMinimo: paraDoubleOuZero(json['estoque_minimo']),
    );
  }

  bool get acabou => estoqueAtual <= 0;
}
