import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../services/api_service.dart';
import '../services/notificacao_service.dart';
import '../utils/formato.dart';
import '../widgets/dialogo_baixa.dart';
import '../widgets/estado_vazio.dart';
import 'configuracao_screen.dart';
import 'detalhe_produto_screen.dart';
import 'scanner_screen.dart';

/// Aba Vencendo: só o que precisa de atenção nos próximos 14 dias.
/// O cadastro e o catálogo ficam na aba Produtos.
class ProdutosVencendoScreen extends StatefulWidget {
  const ProdutosVencendoScreen({super.key});

  @override
  State<ProdutosVencendoScreen> createState() => ProdutosVencendoScreenState();
}

class ProdutosVencendoScreenState extends State<ProdutosVencendoScreen> {
  final ApiService _api = ApiService();

  bool _carregando = true;
  Object? _erro;
  List<Lote> _lotes = [];

  final int _janelaDias = NotificacaoService.janelaDias;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  /// Chamado de fora (pela HomeScreen) quando a aba volta a ficar visível.
  void recarregar() => _carregar();

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      // Uma chamada só: o nome do produto já vem embutido. Antes eram
      // duas (`/produtos` + `/alertas/vencendo`) casadas no celular, em
      // toda troca de aba.
      final lotes = await _api.lotesVencendo(dias: _janelaDias);
      if (!mounted) return;
      setState(() {
        _lotes = lotes;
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

  Future<void> _abrirConfiguracoes() async {
    final mudou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const ConfiguracaoScreen()),
    );
    if (mudou == true) _carregar();
  }

  void _avisar(String texto, {bool erro = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(texto),
        backgroundColor: erro ? Colors.red.shade700 : null,
      ),
    );
  }

  /// Bipa o produto e abre a tela dele com validades, custo e ações.
  Future<void> _biparEAbrirProduto() async {
    final codigo = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    if (codigo == null || !mounted) return;

    try {
      // Busca no servidor em vez de filtrar a lista baixada: o produto
      // pode existir e não estar vencendo, e aí não estaria na lista.
      final achados = await _api.listarProdutos(busca: codigo);
      final exato = achados.where((p) => p.codigoBarras == codigo).toList();

      if (!mounted) return;
      if (exato.isEmpty) {
        _avisar('Produto não cadastrado (código $codigo).');
        return;
      }

      final mudou = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => DetalheProdutoScreen(produto: exato.first),
        ),
      );
      if (mudou == true) _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _alternarNotificacoes() async {
    final ligado = await NotificacaoService.alternar();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ligado
              ? 'Notificações ligadas — checagem diária às '
                  '${NotificacaoService.horaAlerta}h.'
              : 'Notificações desligadas.',
        ),
        action: ligado
            ? const SnackBarAction(
                label: 'Testar',
                onPressed: NotificacaoService.verificarEAvisar,
              )
            : null,
      ),
    );
  }

  /// Baixa com quantidade — total ou parcial.
  Future<void> _darBaixa(Lote lote, String tipo) async {
    final baixa = await perguntarBaixa(context, lote: lote, tipo: tipo);
    if (baixa == null) return;

    try {
      await _api.registrarSaida(
        loteId: lote.id,
        quantidade: baixa.quantidade,
        tipo: baixa.tipo,
      );
      _avisar(
        baixa.ehPerda
            ? 'Perda de ${quantidade(baixa.quantidade)} registrada.'
            : 'Venda de ${quantidade(baixa.quantidade)} registrada.',
      );
      // O aviso daquele lote não pode continuar agendado depois da baixa.
      ReagendarAoMudar.dispare();
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  /// Corrige a validade — a operação mais comum do dia a dia.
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
      _avisar('Validade corrigida para ${dataBr(nova)}.');
      ReagendarAoMudar.dispare();
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _excluir(Lote lote) async {
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir lote'),
        content: Text(
          'Apagar o lote de "${lote.nomeOuPlaceholder}"?\n\n'
          'Use isso só se o cadastro foi feito errado. Se o produto '
          'venceu ou foi vendido, registre a baixa — assim o histórico '
          'do painel continua certo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmou != true) return;

    try {
      await _api.excluirLote(lote.id);
      _avisar('Lote excluído. O histórico dele continua no sistema.');
      ReagendarAoMudar.dispare();
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  // ------------------------------------------------------------ build ----

  @override
  Widget build(BuildContext context) {
    final notifOn = NotificacaoService.ativo;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Vencendo'),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_scanner),
            tooltip: 'Bipar produto',
            onPressed: _biparEAbrirProduto,
          ),
          IconButton(
            icon: Icon(
              notifOn
                  ? Icons.notifications_active
                  : Icons.notifications_off_outlined,
            ),
            tooltip:
                notifOn ? 'Notificações ligadas' : 'Notificações desligadas',
            onPressed: _alternarNotificacoes,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Configurações',
            onPressed: _abrirConfiguracoes,
          ),
        ],
      ),
      body: _corpo(),
    );
  }

  Widget _corpo() {
    if (_carregando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erro != null) {
      return CartaoDeErro(
        erro: _erro!,
        aoTentarDeNovo: _carregar,
        aoAbrirConfiguracoes: _abrirConfiguracoes,
      );
    }
    if (_lotes.isEmpty) {
      return RefreshIndicator(
        onRefresh: _carregar,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.6,
              child: EstadoVazio(
                icone: Icons.check_circle_outline,
                titulo: 'Nada vencendo',
                descricao: 'Nenhum produto vence nos próximos '
                    '$_janelaDias dias.',
              ),
            ),
          ],
        ),
      );
    }

    final totalRisco = _lotes.fold<double>(0, (s, l) => s + l.valorCusto);
    final totalMargem = _lotes.fold<double>(0, (s, l) => s + l.margem);

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: _lotes.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) return _resumo(totalRisco, totalMargem);
          return _cartao(_lotes[i - 1]);
        },
      ),
    );
  }

  Widget _resumo(double custo, double margem) {
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_lotes.length} lote(s) precisam de atenção',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  '${moeda(custo)} de custo · ${moeda(margem)} de margem '
                  'em jogo',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cartao(Lote lote) {
    final dias = lote.diasParaVencer;
    final cor = dias < 0
        ? Colors.red
        : dias <= 3
            ? Colors.deepOrange
            : Colors.amber.shade800;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 6,
                  height: 42,
                  decoration: BoxDecoration(
                    color: cor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        lote.nomeOuPlaceholder,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${situacaoValidade(dias)} · '
                        '${dataBr(lote.dataValidade)}',
                        style: TextStyle(
                          color: cor,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${lote.quantidadeFormatada}'
                        '${lote.precoCusto != null ? ' · ${moeda(lote.valorCusto)} de custo' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Mais ações',
                  onSelected: (acao) {
                    switch (acao) {
                      case 'validade':
                        _corrigirValidade(lote);
                      case 'excluir':
                        _excluir(lote);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'validade',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_calendar_outlined),
                        title: Text('Corrigir validade'),
                      ),
                    ),
                    PopupMenuItem(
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
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => _darBaixa(lote, 'saida_perda'),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Perdi'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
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
