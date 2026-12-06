import '../utils/formato.dart';

/// Espelha o schema LoteComProduto do backend.
///
/// Duas mudanças importantes em relação à versão anterior:
///
/// * **Quantidade é `double`.** Mercado de bairro vende a granel, e com
///   `int` não havia como registrar 1,5 kg de queijo.
/// * **`produtoNome` e `diasParaVencer` vêm do servidor.** Antes o app
///   buscava `/alertas/vencendo` e `/produtos` e casava os dois no
///   celular, em toda troca de aba e em todo reagendamento de
///   notificação — duas viagens de rede onde uma resolve.
class Lote {
  final int id;
  final int produtoId;
  final double quantidadeAtual;
  final DateTime dataValidade;
  final DateTime? dataEntrada;
  final String? fornecedor;
  final double? precoCusto;
  final double? precoVenda;

  /// Vem do servidor. Pode faltar nas rotas que devolvem `LoteRead`
  /// puro (sem o produto embutido), como a lista de lotes de um produto
  /// — ali a tela já sabe de que produto se trata.
  final String? produtoNome;
  final String unidadeMedida;

  /// Calculado pelo servidor, que é quem tem a data de referência certa.
  final int? _diasDoServidor;

  const Lote({
    required this.id,
    required this.produtoId,
    required this.quantidadeAtual,
    required this.dataValidade,
    this.dataEntrada,
    this.fornecedor,
    this.precoCusto,
    this.precoVenda,
    this.produtoNome,
    this.unidadeMedida = 'un',
    int? diasParaVencer,
  }) : _diasDoServidor = diasParaVencer;

  factory Lote.fromJson(Map<String, dynamic> json) {
    return Lote(
      id: json['id'] as int,
      produtoId: json['produto_id'] as int,
      quantidadeAtual: paraDoubleOuZero(json['quantidade_atual']),
      dataValidade: DateTime.parse(json['data_validade'] as String),
      dataEntrada: json['data_entrada'] != null
          ? DateTime.parse(json['data_entrada'] as String)
          : null,
      fornecedor: json['fornecedor'] as String?,
      precoCusto: paraDouble(json['preco_custo']),
      precoVenda: paraDouble(json['preco_venda']),
      produtoNome: json['produto_nome'] as String?,
      unidadeMedida: json['produto_unidade'] as String? ?? 'un',
      diasParaVencer: json['dias_para_vencer'] as int?,
    );
  }

  /// Dias que faltam pra vencer. Negativo = já venceu.
  ///
  /// Usa o número do servidor quando ele vem; só calcula localmente
  /// quando a rota não traz (e aí o relógio do celular é o que há).
  int get diasParaVencer {
    if (_diasDoServidor != null) return _diasDoServidor;
    final hoje = DateTime.now();
    final hojeSemHora = DateTime(hoje.year, hoje.month, hoje.day);
    final validadeSemHora =
        DateTime(dataValidade.year, dataValidade.month, dataValidade.day);
    return validadeSemHora.difference(hojeSemHora).inDays;
  }

  bool get vencido => diasParaVencer < 0;

  double get valorCusto => (precoCusto ?? 0) * quantidadeAtual;
  double get valorVenda => (precoVenda ?? 0) * quantidadeAtual;

  /// O que se deixa de ganhar se este lote for pro lixo.
  double get margem => valorVenda - valorCusto;

  String get nomeOuPlaceholder => produtoNome ?? 'Produto #$produtoId';

  String get quantidadeFormatada =>
      quantidadeComUnidade(quantidadeAtual, unidadeMedida);
}

/// Uma linha do histórico de perdas (`GET /relatorios/perdas`).
class PerdaMensal {
  final int ano;
  final int mes;
  final double valorCusto;
  final double valorVenda;
  final double quantidade;
  final int lotes;

  const PerdaMensal({
    required this.ano,
    required this.mes,
    required this.valorCusto,
    required this.valorVenda,
    required this.quantidade,
    required this.lotes,
  });

  factory PerdaMensal.fromJson(Map<String, dynamic> json) {
    return PerdaMensal(
      ano: json['ano'] as int,
      mes: json['mes'] as int,
      valorCusto: paraDoubleOuZero(json['valor_custo']),
      valorVenda: paraDoubleOuZero(json['valor_venda']),
      quantidade: paraDoubleOuZero(json['quantidade']),
      lotes: json['lotes'] as int,
    );
  }

  double get margemPerdida => valorVenda - valorCusto;
  String get rotulo => mesAno(ano, mes);
}

/// Resumo do painel (`GET /relatorios/painel`), calculado no servidor.
class ResumoPainel {
  final double valorEmRisco;
  final double valorVencido;
  final double valorEmEstoque;
  final double vendaEmRisco;
  final double vendaVencida;
  final double margemEmRisco;
  final int qtdLotesEmRisco;
  final int qtdLotesVencidos;
  final int lotesSemCusto;
  final int lotesSemPrecoVenda;
  final int janelaDias;

  const ResumoPainel({
    required this.valorEmRisco,
    required this.valorVencido,
    required this.valorEmEstoque,
    required this.vendaEmRisco,
    required this.vendaVencida,
    required this.margemEmRisco,
    required this.qtdLotesEmRisco,
    required this.qtdLotesVencidos,
    required this.lotesSemCusto,
    required this.lotesSemPrecoVenda,
    required this.janelaDias,
  });

  factory ResumoPainel.fromJson(Map<String, dynamic> json) {
    return ResumoPainel(
      valorEmRisco: paraDoubleOuZero(json['valor_em_risco']),
      valorVencido: paraDoubleOuZero(json['valor_vencido']),
      valorEmEstoque: paraDoubleOuZero(json['valor_em_estoque']),
      vendaEmRisco: paraDoubleOuZero(json['venda_em_risco']),
      vendaVencida: paraDoubleOuZero(json['venda_vencida']),
      margemEmRisco: paraDoubleOuZero(json['margem_em_risco']),
      qtdLotesEmRisco: json['qtd_lotes_em_risco'] as int,
      qtdLotesVencidos: json['qtd_lotes_vencidos'] as int,
      lotesSemCusto: json['lotes_sem_custo'] as int,
      lotesSemPrecoVenda: json['lotes_sem_preco_venda'] as int,
      janelaDias: json['janela_dias'] as int,
    );
  }
}

/// Uma movimentação do histórico (`GET /lotes/{id}/movimentacoes`).
class Movimentacao {
  final int id;
  final String tipo;
  final String origem;
  final double quantidade;
  final DateTime data;
  final String? observacao;
  final String? autor;

  const Movimentacao({
    required this.id,
    required this.tipo,
    required this.origem,
    required this.quantidade,
    required this.data,
    this.observacao,
    this.autor,
  });

  factory Movimentacao.fromJson(Map<String, dynamic> json) {
    return Movimentacao(
      id: json['id'] as int,
      tipo: json['tipo'] as String,
      origem: json['origem'] as String,
      quantidade: paraDoubleOuZero(json['quantidade']),
      // O servidor manda UTC com sufixo Z; `toLocal` traz pro fuso do
      // aparelho, que é o que a pessoa espera ver.
      data: DateTime.parse(json['data'] as String).toLocal(),
      observacao: json['observacao'] as String?,
      autor: json['autor'] as String?,
    );
  }

  String get descricaoTipo => switch (tipo) {
        'entrada' => 'Entrada',
        'saida_venda' => 'Venda',
        'saida_perda' => 'Perda',
        'ajuste' => 'Ajuste de inventário',
        _ => tipo,
      };
}
