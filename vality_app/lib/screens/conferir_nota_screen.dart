import 'package:flutter/material.dart';

import '../models/nota_entrada.dart';
import '../services/api_service.dart';
import '../services/notificacao_service.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';
import '../widgets/etiqueta.dart';
import '../widgets/estado_vazio.dart';

/// Conferência da nota: preencher a validade de cada item.
///
/// Esta é a tela que torna a importação de NF-e útil. A nota já traz
/// produto, código de barras, quantidade e custo; o que falta é a
/// validade, que só existe impressa na embalagem. Então a pessoa anda
/// com o celular pela mercadoria, toca no item, escolhe a data e segue.
///
/// Nenhum item vira estoque até ela tocar em "Lançar no estoque".
class ConferirNotaScreen extends StatefulWidget {
  const ConferirNotaScreen({super.key, required this.notaId});

  final int notaId;

  @override
  State<ConferirNotaScreen> createState() => _ConferirNotaScreenState();
}

class _ConferirNotaScreenState extends State<ConferirNotaScreen> {
  final ApiService _api = ApiService();

  bool _carregando = true;
  bool _lancando = false;
  Object? _erro;
  NotaEntrada? _nota;
  bool _mudouAlgo = false;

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
      final nota = await _api.obterNota(widget.notaId);
      if (!mounted) return;
      setState(() {
        _nota = nota;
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

  /// Escolhe a validade do item. É a ação principal da tela, então o
  /// toque no item inteiro já abre o calendário — sem botão intermediário.
  Future<void> _escolherValidade(ItemNota item) async {
    final hoje = DateTime.now();
    final escolhida = await showDatePicker(
      context: context,
      initialDate: item.dataValidade ?? hoje.add(const Duration(days: 30)),
      firstDate: hoje.subtract(const Duration(days: 365)),
      lastDate: hoje.add(const Duration(days: 365 * 5)),
      helpText: 'Validade de ${item.nomeExibido}',
      cancelText: 'Cancelar',
      confirmText: 'Confirmar',
      fieldLabelText: 'Digite a data',
      fieldHintText: 'dd/mm/aaaa',
    );
    if (escolhida == null) return;

    await _salvarItem(item, dataValidade: escolhida);
  }

  Future<void> _definirPrecoVenda(ItemNota item) async {
    final ctrl = TextEditingController(
      text: item.precoVenda != null
          ? item.precoVenda!.toStringAsFixed(2).replaceAll('.', ',')
          : '',
    );

    final valor = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Preço de venda'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.nomeExibido,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'Custo na nota: ${moeda(item.valorUnitario)}',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Preço de venda',
                prefixText: 'R\$ ',
                border: OutlineInputBorder(),
                helperText: 'Alimenta o cálculo de margem perdida',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final n = double.tryParse(ctrl.text.trim().replaceAll(',', '.'));
              Navigator.pop(ctx, n);
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );

    if (valor == null || valor < 0) return;
    await _salvarItem(item, precoVenda: valor);
  }

  Future<void> _alternarIgnorado(ItemNota item) async {
    await _salvarItem(item, ignorado: !item.ignorado);
  }

  Future<void> _salvarItem(
    ItemNota item, {
    DateTime? dataValidade,
    double? precoVenda,
    bool? ignorado,
  }) async {
    try {
      await _api.atualizarItemNota(
        notaId: widget.notaId,
        itemId: item.id,
        dataValidade: dataValidade,
        precoVenda: precoVenda,
        ignorado: ignorado,
      );
      _mudouAlgo = true;
      await _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _lancar() async {
    final nota = _nota;
    if (nota == null) return;

    final prontos = nota.itens.where((i) => i.prontoParaLancar).length;
    final pendentes = nota.pendentes.length;

    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.inventory, size: 40),
        title: const Text('Lançar no estoque'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$prontos item(ns) com validade vão virar lote.'),
            if (pendentes > 0) ...[
              const SizedBox(height: 10),
              Text(
                '$pendentes item(ns) ainda sem validade ficam de fora — '
                'a nota continua aberta pra você terminar depois.',
                style: context.textos.bodySmall
                    ?.copyWith(color: context.cores.onSurfaceVariant),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Lançar'),
          ),
        ],
      ),
    );
    if (confirmou != true) return;

    setState(() => _lancando = true);
    try {
      final resultado = await _api.confirmarNota(widget.notaId);
      _mudouAlgo = true;
      // Entrou mercadoria nova: os avisos de validade mudam.
      ReagendarAoMudar.dispare();
      _avisar(resultado.resumo);
      await _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    } finally {
      if (mounted) setState(() => _lancando = false);
    }
  }

  // ------------------------------------------------------------ build ----

  @override
  Widget build(BuildContext context) {
    final nota = _nota;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (_, __) {},
      child: Scaffold(
        appBar: AppBar(
          title: Text(nota?.titulo ?? 'Conferir nota'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context, _mudouAlgo),
          ),
        ),
        body: _corpo(),
        bottomNavigationBar: nota != null && nota.prontaParaConfirmar
            ? _barraInferior(nota)
            : null,
      ),
    );
  }

  Widget _barraInferior(NotaEntrada nota) {
    final prontos = nota.itens.where((i) => i.prontoParaLancar).length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          onPressed: _lancando ? null : _lancar,
          icon: _lancando
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.inventory),
          label: Text(
            _lancando ? 'Lançando...' : 'Lançar $prontos item(ns) no estoque',
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
      ),
    );
  }

  Widget _corpo() {
    if (_carregando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erro != null) {
      return CartaoDeErro(erro: _erro!, aoTentarDeNovo: _carregar);
    }
    final nota = _nota!;

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _cabecalho(nota),
          ...nota.itens.map(_cartaoItem),
        ],
      ),
    );
  }

  Widget _cabecalho(NotaEntrada nota) {
    final pendentes = nota.pendentes.length;

    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pendentes > 0
            ? context.estados.atencao.fundo
            : context.estados.positivo.fundo,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: pendentes > 0
              ? context.estados.atencao.borda
              : context.estados.positivo.borda,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            nota.subtitulo,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            pendentes > 0
                ? 'Faltam $pendentes validade(s). Toque no item pra '
                    'escolher a data.'
                : nota.confirmada
                    ? 'Nota conferida e lançada por completo.'
                    : 'Todas as validades preenchidas.',
            style: const TextStyle(fontSize: 13),
          ),
          if (nota.dataEmissao != null || nota.valorTotal != null) ...[
            const SizedBox(height: 8),
            Text(
              [
                if (nota.dataEmissao != null)
                  'Emitida em ${dataBr(nota.dataEmissao!)}',
                if (nota.valorTotal != null) 'Total ${moeda(nota.valorTotal)}',
              ].join(' · '),
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cartaoItem(ItemNota item) {
    // Quatro estados possíveis do item, e a cor sai do tema em todos:
    // lançado, ignorado, pronto pra lançar, e faltando validade — que é
    // o único que pede ação de quem está conferindo.
    final cor = item.lancado
        ? context.estados.positivo
        : item.ignorado
            ? context.estados.neutro
            : item.dataValidade != null
                ? context.cores.destaque
                : context.estados.atencao;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Opacity(
        opacity: item.ignorado ? 0.55 : 1,
        child: InkWell(
          onTap: item.lancado || item.ignorado
              ? null
              : () => _escolherValidade(item),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.nomeExibido,
                            style: context.textos.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${item.quantidadeFormatada} · '
                            '${moeda(item.valorUnitario)} un · '
                            'total ${moeda(item.valorTotal)}',
                            style: context.textos.bodySmall?.copyWith(
                              color: context.cores.onSurfaceVariant,
                            ),
                          ),
                          if (item.codigoBarras != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              item.codigoBarras!,
                              style: context.textos.labelSmall?.copyWith(
                                fontFamily: 'monospace',
                                color: context.cores.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!item.lancado)
                      IconButton(
                        icon: Icon(
                          item.ignorado
                              ? Icons.undo
                              : Icons.remove_circle_outline,
                          size: 20,
                        ),
                        tooltip: item.ignorado
                            ? 'Voltar a considerar'
                            : 'Não lançar este item',
                        onPressed: () => _alternarIgnorado(item),
                      ),
                  ],
                ),

                const SizedBox(height: 10),

                // O estado do item em uma linha: o que já está resolvido
                // e o que falta.
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (item.lancado)
                      Etiqueta(
                        texto: 'Lançado no estoque',
                        icone: Icons.check_circle,
                        estado: cor,
                      )
                    else if (item.ignorado)
                      Etiqueta(
                        texto: 'Ignorado',
                        icone: Icons.remove_circle,
                        estado: cor,
                      )
                    else if (item.dataValidade != null)
                      Etiqueta(
                        texto: 'Vence ${dataBr(item.dataValidade!)}',
                        icone: Icons.event_available,
                        estado: cor,
                      )
                    else
                      Etiqueta(
                        texto: 'Toque pra pôr a validade',
                        icone: Icons.event_busy,
                        estado: cor,
                      ),
                    if (item.reconhecido)
                      Etiqueta(
                        texto: 'No catálogo',
                        icone: Icons.link,
                        estado: context.cores.destaque,
                      )
                    else if (!item.lancado)
                      Etiqueta(
                        texto: 'Produto novo',
                        icone: Icons.fiber_new,
                        estado: context.cores.alternativo,
                      ),
                    if (!item.lancado && !item.ignorado)
                      ActionChip(
                        avatar: const Icon(Icons.sell_outlined, size: 15),
                        label: Text(
                          item.precoVenda != null
                              ? 'Venda ${moeda(item.precoVenda)}'
                              : 'Pôr preço de venda',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onPressed: () => _definirPrecoVenda(item),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
