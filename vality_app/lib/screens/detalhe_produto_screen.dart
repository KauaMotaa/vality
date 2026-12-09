import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../models/produto.dart';
import '../services/api_service.dart';
import '../services/notificacao_service.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';
import '../widgets/dialogo_baixa.dart';
import '../widgets/estado_vazio.dart';

/// Tudo de um produto: lotes com saldo, lotes zerados e ações.
class DetalheProdutoScreen extends StatefulWidget {
  const DetalheProdutoScreen({super.key, required this.produto});

  final Produto produto;

  @override
  State<DetalheProdutoScreen> createState() => _DetalheProdutoScreenState();
}

class _DetalheProdutoScreenState extends State<DetalheProdutoScreen> {
  final ApiService _api = ApiService();

  bool _carregando = true;
  Object? _erro;
  bool _mudouAlgo = false;

  List<Lote> _comEstoque = [];
  List<Lote> _zerados = [];

  String get _unidade => widget.produto.unidadeMedida;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final todos = await _api.lotesDoProduto(widget.produto.id);
      if (!mounted) return;
      setState(() {
        _comEstoque = todos.where((l) => l.quantidadeAtual > 0).toList()
          ..sort((a, b) => a.dataValidade.compareTo(b.dataValidade));
        _zerados = todos.where((l) => l.quantidadeAtual <= 0).toList();
        _carregando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _erro = e;
        _carregando = false;
      });
    }
  }

  void _avisar(String texto, {bool erro = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(texto),
        backgroundColor: erro ? context.cores.errorContainer : null,
        showCloseIcon: erro,
      ),
    );
  }

  /// A lista vem de `/produtos/{id}/lotes`, que devolve `LoteRead` puro
  /// (sem nome do produto). Aqui a tela já sabe de quem é, então
  /// preenche na mão o que os diálogos precisam mostrar.
  Lote _comNome(Lote lote) => Lote(
        id: lote.id,
        produtoId: lote.produtoId,
        quantidadeAtual: lote.quantidadeAtual,
        dataValidade: lote.dataValidade,
        dataEntrada: lote.dataEntrada,
        fornecedor: lote.fornecedor,
        precoCusto: lote.precoCusto,
        precoVenda: lote.precoVenda,
        produtoNome: widget.produto.nome,
        unidadeMedida: _unidade,
      );

  Future<void> _darBaixa(Lote lote, String tipo) async {
    final baixa = await perguntarBaixa(
      context,
      lote: _comNome(lote),
      tipo: tipo,
    );
    if (baixa == null) return;

    try {
      await _api.registrarSaida(
        loteId: lote.id,
        quantidade: baixa.quantidade,
        tipo: baixa.tipo,
      );
      _mudouAlgo = true;
      ReagendarAoMudar.dispare();
      _avisar(
        baixa.ehPerda
            ? 'Perda de ${quantidade(baixa.quantidade)} registrada.'
            : 'Venda de ${quantidade(baixa.quantidade)} registrada.',
      );
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  /// Baixa por produto em FEFO: o sistema escolhe o lote que vence antes.
  Future<void> _baixaFefo(String tipo) async {
    final total = _comEstoque.fold<double>(0, (s, l) => s + l.quantidadeAtual);
    if (total <= 0) return;

    final falso = Lote(
      id: -1,
      produtoId: widget.produto.id,
      quantidadeAtual: total,
      dataValidade: _comEstoque.first.dataValidade,
      produtoNome: widget.produto.nome,
      unidadeMedida: _unidade,
    );

    final baixa = await perguntarBaixa(context, lote: falso, tipo: tipo);
    if (baixa == null) return;

    try {
      final lotesUsados = await _api.registrarSaidaFefo(
        produtoId: widget.produto.id,
        quantidade: baixa.quantidade,
        tipo: baixa.tipo,
      );
      _mudouAlgo = true;
      ReagendarAoMudar.dispare();
      _avisar(
        'Baixa de ${quantidade(baixa.quantidade)} registrada em '
        '$lotesUsados lote(s), começando pelo que vence antes.',
      );
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _contar(Lote lote) async {
    final contada = await perguntarContagem(context, lote: _comNome(lote));
    if (contada == null) return;

    try {
      final mudou = await _api.ajustarLote(
        loteId: lote.id,
        quantidadeContada: contada,
      );
      _mudouAlgo = true;
      _avisar(
        mudou
            ? 'Ajuste registrado no histórico.'
            : 'A contagem confere com o sistema. Nada a ajustar.',
      );
      if (mudou) {
        ReagendarAoMudar.dispare();
        _carregar();
      }
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _corrigirValidade(Lote lote) async {
    final hoje = DateTime.now();
    final nova = await showDatePicker(
      context: context,
      initialDate: lote.dataValidade,
      firstDate: hoje.subtract(const Duration(days: 365 * 2)),
      lastDate: hoje.add(const Duration(days: 365 * 5)),
      helpText: 'Corrigir validade',
      cancelText: 'Cancelar',
      confirmText: 'Salvar',
      fieldLabelText: 'Digite a data',
      fieldHintText: 'dd/mm/aaaa',
    );
    if (nova == null) return;

    try {
      await _api.atualizarLote(lote.id, dataValidade: nova);
      _mudouAlgo = true;
      ReagendarAoMudar.dispare();
      _avisar('Validade corrigida para ${dataBr(nova)}.');
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _corrigirPrecos(Lote lote) async {
    final custoCtrl = TextEditingController(
      text: lote.precoCusto?.toStringAsFixed(2).replaceAll('.', ',') ?? '',
    );
    final vendaCtrl = TextEditingController(
      text: lote.precoVenda?.toStringAsFixed(2).replaceAll('.', ',') ?? '',
    );

    final salvar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Preços do lote'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: custoCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Preço de custo',
                prefixText: 'R\$ ',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: vendaCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Preço de venda',
                prefixText: 'R\$ ',
                border: OutlineInputBorder(),
                helperText: 'Usado pra calcular a margem perdida',
                helperMaxLines: 2,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (salvar != true) return;

    final custo = double.tryParse(custoCtrl.text.trim().replaceAll(',', '.'));
    final venda = double.tryParse(vendaCtrl.text.trim().replaceAll(',', '.'));

    try {
      await _api.atualizarLote(
        lote.id,
        precoCusto: custo,
        precoVenda: venda,
      );
      _mudouAlgo = true;
      _avisar('Preços atualizados. Os relatórios já fechados não mudam.');
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _verHistorico(Lote lote) async {
    try {
      final movs = await _api.movimentacoesDoLote(lote.id);
      if (!mounted) return;

      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(
              'Histórico do lote',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              'Validade ${dataBr(lote.dataValidade)}',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            if (movs.isEmpty)
              const Text('Nenhuma movimentação registrada.')
            else
              ...movs.map(
                (m) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(_icone(m.tipo), size: 20),
                  title: Text(
                    '${m.descricaoTipo} · '
                    '${quantidadeComUnidade(m.quantidade, _unidade)}',
                  ),
                  subtitle: Text(
                    [
                      '${dataBr(m.data)} às '
                          '${m.data.hour.toString().padLeft(2, '0')}:'
                          '${m.data.minute.toString().padLeft(2, '0')}',
                      if (m.autor != null && m.autor!.isNotEmpty)
                        'por ${m.autor}',
                      if (m.observacao != null) m.observacao!,
                    ].join(' · '),
                  ),
                ),
              ),
          ],
        ),
      );
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  IconData _icone(String tipo) => switch (tipo) {
        'entrada' => Icons.add_circle_outline,
        'saida_venda' => Icons.point_of_sale,
        'saida_perda' => Icons.delete_outline,
        'ajuste' => Icons.fact_check_outlined,
        _ => Icons.circle_outlined,
      };

  Future<void> _excluirLote(Lote lote) async {
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir lote'),
        content: const Text(
          'Use isso só se o cadastro foi feito errado. Se o produto '
          'venceu ou foi vendido, registre a baixa — assim o painel '
          'continua sabendo o que aconteceu.\n\n'
          'O histórico do lote continua no sistema de qualquer forma.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.cores.error,
              foregroundColor: ctx.cores.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmou != true) return;

    try {
      await _api.excluirLote(lote.id);
      _mudouAlgo = true;
      ReagendarAoMudar.dispare();
      _avisar('Lote excluído.');
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  // ------------------------------------------------------------ build ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.produto.nome),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context, _mudouAlgo),
        ),
      ),
      body: _corpo(),
    );
  }

  Widget _corpo() {
    if (_carregando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erro != null) {
      return CartaoDeErro(erro: _erro!, aoTentarDeNovo: _carregar);
    }
    if (_comEstoque.isEmpty && _zerados.isEmpty) {
      return const EstadoVazio(
        icone: Icons.inbox_outlined,
        titulo: 'Nenhum lote',
        descricao: 'Este produto não tem entrada registrada. Use "Nova '
            'entrada" na aba Produtos.',
      );
    }

    final total = _comEstoque.fold<double>(0, (s, l) => s + l.quantidadeAtual);
    final custo = _comEstoque.fold<double>(0, (s, l) => s + l.valorCusto);

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _resumo(total, custo),
          if (_comEstoque.isNotEmpty) ...[
            _tituloSecao('Lotes em estoque', _comEstoque.length),
            ..._comEstoque.map((l) => _cartaoLote(l, ativo: true)),
          ],
          if (_zerados.isNotEmpty) ...[
            _tituloSecao('Lotes zerados', _zerados.length),
            ..._zerados.map((l) => _cartaoLote(l, ativo: false)),
          ],
        ],
      ),
    );
  }

  Widget _resumo(double total, double custo) {
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.cores.primaryContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.cores.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${quantidadeComUnidade(total, _unidade)} em estoque',
            style: context.textos.titleMedium?.copyWith(
              color: context.cores.onPrimaryContainer,
            ),
          ),
          if (custo > 0) ...[
            const SizedBox(height: 2),
            Text(
              '${moeda(custo)} de custo em ${_comEstoque.length} lote(s)',
              style: context.textos.bodySmall?.copyWith(
                color: context.cores.onPrimaryContainer,
              ),
            ),
          ],
          if (_comEstoque.length > 1) ...[
            const SizedBox(height: 12),
            Text(
              'Baixa automática pelo lote que vence antes:',
              style: context.textos.bodySmall?.copyWith(
                color: context.cores.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _baixaFefo('saida_venda'),
                    icon: const Icon(Icons.point_of_sale, size: 16),
                    label: const Text('Vendi'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _baixaFefo('saida_perda'),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Perdi'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.cores.error,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tituloSecao(String texto, int quantos) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Text(
          '$texto ($quantos)',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      );

  Widget _cartaoLote(Lote lote, {required bool ativo}) {
    final dias = lote.diasParaVencer;
    // Mesma régua da aba Vencendo — vem do tema, não daqui.
    final estado =
        ativo ? context.estados.paraDias(dias) : context.estados.neutro;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Vence ${dataBr(lote.dataValidade)}',
                        style: context.textos.titleSmall?.copyWith(
                          color: estado.conteudo,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ativo
                            ? '${situacaoValidade(dias)} · '
                                '${quantidadeComUnidade(lote.quantidadeAtual, _unidade)}'
                            : 'Zerado',
                        style: context.textos.bodySmall
                            ?.copyWith(color: context.cores.onSurfaceVariant),
                      ),
                      if (lote.precoCusto != null ||
                          lote.precoVenda != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (lote.precoCusto != null)
                              'custo ${moeda(lote.precoCusto)}',
                            if (lote.precoVenda != null)
                              'venda ${moeda(lote.precoVenda)}',
                          ].join(' · '),
                          style: context.textos.labelSmall
                              ?.copyWith(color: context.cores.onSurfaceVariant),
                        ),
                      ],
                      if (lote.fornecedor != null &&
                          lote.fornecedor!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          lote.fornecedor!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textos.labelSmall
                              ?.copyWith(color: context.cores.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Mais ações',
                  onSelected: (acao) {
                    switch (acao) {
                      case 'validade':
                        _corrigirValidade(lote);
                      case 'precos':
                        _corrigirPrecos(lote);
                      case 'contar':
                        _contar(lote);
                      case 'historico':
                        _verHistorico(lote);
                      case 'excluir':
                        _excluirLote(lote);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'validade',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_calendar_outlined),
                        title: Text('Corrigir validade'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'precos',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.sell_outlined),
                        title: Text('Preços'),
                      ),
                    ),
                    if (ativo)
                      const PopupMenuItem(
                        value: 'contar',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.fact_check_outlined),
                          title: Text('Contar estoque'),
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'historico',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.history),
                        title: Text('Ver histórico'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'excluir',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.delete_outline),
                        title: Text('Excluir lote'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (ativo)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () => _darBaixa(lote, 'saida_perda'),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Perdi'),
                    style: TextButton.styleFrom(
                      foregroundColor: context.cores.error,
                    ),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    onPressed: () => _darBaixa(lote, 'saida_venda'),
                    icon: const Icon(Icons.point_of_sale, size: 18),
                    label: const Text('Vendi'),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
