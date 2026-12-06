import '../utils/formato.dart';

/// Rascunho de entrada vindo do XML da NF-e.
///
/// O fluxo é de dois passos: importar monta o rascunho sem tocar no
/// estoque; depois a pessoa confere preenchendo só a **validade** de
/// cada item — o único dado que a nota não tem.
class NotaEntrada {
  final int id;
  final String? chave;
  final String? numero;
  final String? serie;
  final String? fornecedor;
  final String? fornecedorCnpj;
  final DateTime? dataEmissao;
  final double? valorTotal;
  final DateTime importadaEm;
  final DateTime? confirmadaEm;
  final List<ItemNota> itens;

  const NotaEntrada({
    required this.id,
    this.chave,
    this.numero,
    this.serie,
    this.fornecedor,
    this.fornecedorCnpj,
    this.dataEmissao,
    this.valorTotal,
    required this.importadaEm,
    this.confirmadaEm,
    required this.itens,
  });

  factory NotaEntrada.fromJson(Map<String, dynamic> json) {
    return NotaEntrada(
      id: json['id'] as int,
      chave: json['chave'] as String?,
      numero: json['numero'] as String?,
      serie: json['serie'] as String?,
      fornecedor: json['fornecedor'] as String?,
      fornecedorCnpj: json['fornecedor_cnpj'] as String?,
      dataEmissao: json['data_emissao'] != null
          ? DateTime.parse(json['data_emissao'] as String)
          : null,
      valorTotal: paraDouble(json['valor_total']),
      importadaEm: DateTime.parse(json['importada_em'] as String).toLocal(),
      confirmadaEm: json['confirmada_em'] != null
          ? DateTime.parse(json['confirmada_em'] as String).toLocal()
          : null,
      itens: (json['itens'] as List<dynamic>? ?? [])
          .map((e) => ItemNota.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  bool get confirmada => confirmadaEm != null;

  String get titulo {
    final n = numero;
    return n != null && n.isNotEmpty ? 'Nota $n' : 'Nota importada';
  }

  String get subtitulo => fornecedor ?? 'Fornecedor não informado';

  /// Itens que ainda precisam de atenção — é o número que a tela mostra
  /// como "faltam N".
  List<ItemNota> get pendentes =>
      itens.where((i) => i.precisaDeAtencao).toList();

  List<ItemNota> get lancados => itens.where((i) => i.lancado).toList();

  bool get prontaParaConfirmar =>
      itens.any((i) => i.prontoParaLancar) && !confirmada;
}

/// Um item da nota, já casado com o catálogo quando o EAN bate.
class ItemNota {
  final int id;
  final String descricao;
  final String? codigoBarras;
  final String? codigoFornecedor;
  final String? unidade;
  final double quantidade;
  final double? valorUnitario;

  /// Preenchido na importação quando o EAN já existe no catálogo.
  /// `null` = produto novo, vai ser cadastrado na confirmação.
  final int? produtoId;
  final String? produtoNome;

  final DateTime? dataValidade;
  final double? precoVenda;
  final bool ignorado;

  /// Quando tem valor, o item já virou lote e não pode mais ser mexido.
  final int? loteId;

  const ItemNota({
    required this.id,
    required this.descricao,
    this.codigoBarras,
    this.codigoFornecedor,
    this.unidade,
    required this.quantidade,
    this.valorUnitario,
    this.produtoId,
    this.produtoNome,
    this.dataValidade,
    this.precoVenda,
    required this.ignorado,
    this.loteId,
  });

  factory ItemNota.fromJson(Map<String, dynamic> json) {
    return ItemNota(
      id: json['id'] as int,
      descricao: json['descricao'] as String,
      codigoBarras: json['codigo_barras'] as String?,
      codigoFornecedor: json['codigo_fornecedor'] as String?,
      unidade: json['unidade'] as String?,
      quantidade: paraDoubleOuZero(json['quantidade']),
      valorUnitario: paraDouble(json['valor_unitario']),
      produtoId: json['produto_id'] as int?,
      produtoNome: json['produto_nome'] as String?,
      dataValidade: json['data_validade'] != null
          ? DateTime.parse(json['data_validade'] as String)
          : null,
      precoVenda: paraDouble(json['preco_venda']),
      ignorado: json['ignorado'] as bool? ?? false,
      loteId: json['lote_id'] as int?,
    );
  }

  bool get lancado => loteId != null;

  bool get reconhecido => produtoId != null;

  bool get prontoParaLancar => !lancado && !ignorado && dataValidade != null;

  bool get precisaDeAtencao => !lancado && !ignorado && dataValidade == null;

  String get nomeExibido => produtoNome ?? descricao;

  double get valorTotal => (valorUnitario ?? 0) * quantidade;

  String get quantidadeFormatada =>
      quantidadeComUnidade(quantidade, unidade ?? 'un');
}

/// Resultado de `POST /nfe/{id}/confirmar`.
class ResultadoConfirmacao {
  final int notaId;
  final int lotesCriados;
  final int produtosCriados;
  final int itensIgnorados;
  final int itensSemValidade;

  const ResultadoConfirmacao({
    required this.notaId,
    required this.lotesCriados,
    required this.produtosCriados,
    required this.itensIgnorados,
    required this.itensSemValidade,
  });

  factory ResultadoConfirmacao.fromJson(Map<String, dynamic> json) {
    return ResultadoConfirmacao(
      notaId: json['nota_id'] as int,
      lotesCriados: json['lotes_criados'] as int,
      produtosCriados: json['produtos_criados'] as int,
      itensIgnorados: json['itens_ignorados'] as int,
      itensSemValidade: json['itens_sem_validade'] as int,
    );
  }

  String get resumo {
    final partes = <String>[];
    if (lotesCriados > 0) partes.add('$lotesCriados lote(s) lançado(s)');
    if (produtosCriados > 0) {
      partes.add('$produtosCriados produto(s) novo(s)');
    }
    if (itensSemValidade > 0) {
      partes.add('$itensSemValidade sem validade (nota continua aberta)');
    }
    if (itensIgnorados > 0) partes.add('$itensIgnorados ignorado(s)');
    return partes.isEmpty ? 'Nada a lançar.' : partes.join(' · ');
  }
}
