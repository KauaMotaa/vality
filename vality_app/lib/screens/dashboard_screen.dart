import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../models/produto.dart';
import '../services/api_service.dart';
import '../utils/formato.dart';
import '../widgets/barras_perdas.dart';
import '../widgets/estado_vazio.dart';

/// Painel financeiro do estoque.
///
/// Os números agora vêm **calculados do servidor**
/// (`/relatorios/painel`). Antes o app baixava todos os lotes e somava
/// no celular, com a regra de "em risco" duplicada entre esta tela e a
/// de alertas — as duas já tinham divergido na janela de dias uma vez.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  final ApiService _api = ApiService();

  bool _carregando = true;
  Object? _erro;

  ResumoPainel? _resumo;
  List<PerdaMensal> _perdas = [];
  List<ProdutoEmRuptura> _ruptura = [];

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  void recarregar() => _carregar();

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      // Em paralelo: três chamadas independentes não precisam ser
      // sequenciais, e na rede da loja isso se nota.
      final resultados = await Future.wait([
        _api.painel(),
        _api.perdasMensais(),
        _api.produtosEmRuptura(),
      ]);
      if (!mounted) return;
      setState(() {
        _resumo = resultados[0] as ResumoPainel;
        _perdas = resultados[1] as List<PerdaMensal>;
        _ruptura = resultados[2] as List<ProdutoEmRuptura>;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Painel'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Atualizar',
            onPressed: _carregar,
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
      return CartaoDeErro(erro: _erro!, aoTentarDeNovo: _carregar);
    }

    final r = _resumo!;

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // O número principal da tela, em destaque: é o que dá pra
          // evitar se alguém agir hoje.
          _destaque(r),

          const SizedBox(height: 16),
          _cartao(
            titulo: 'Já vencido no estoque',
            valor: moeda(r.valorVencido),
            legenda: '${r.qtdLotesVencidos} lote(s) — prejuízo a registrar',
            cor: Colors.red,
            icone: Icons.money_off,
          ),
          const SizedBox(height: 12),
          _cartao(
            titulo: 'Total investido em estoque',
            valor: moeda(r.valorEmEstoque),
            legenda: 'Valor de custo da mercadoria em estoque',
            cor: Colors.teal,
            icone: Icons.inventory_2,
          ),

          if (r.lotesSemCusto > 0 || r.lotesSemPrecoVenda > 0) ...[
            const SizedBox(height: 16),
            _avisoDeHonestidade(r),
          ],

          if (_perdas.isNotEmpty) ...[
            const SizedBox(height: 24),
            BarrasPerdas(perdas: _perdas),
          ],

          if (_ruptura.isNotEmpty) ...[
            const SizedBox(height: 24),
            _secaoRuptura(),
          ],

          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// Em risco, com custo e margem juntos.
  ///
  /// A margem é o número que o dono da loja quer ouvir: o custo é o que
  /// saiu do bolso, a margem é o que deixa de entrar — e é sempre maior.
  /// O sistema só sabia calcular o primeiro, que subestima o problema.
  Widget _destaque(ResumoPainel r) {
    final cores = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      color: Colors.orange.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.orange.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.orange.shade800,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Em risco nos próximos ${r.janelaDias} dias',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              moeda(r.margemEmRisco),
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.orange.shade900,
                  ),
            ),
            Text(
              'de margem que se perde se nada for feito',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cores.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Row(
              children: [
                _mini('Custo', moeda(r.valorEmRisco)),
                const SizedBox(width: 20),
                _mini('Se vender tudo', moeda(r.vendaEmRisco)),
                const SizedBox(width: 20),
                _mini('Lotes', '${r.qtdLotesEmRisco}'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _mini(String rotulo, String valor) {
    final cores = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          rotulo,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cores.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        Text(
          valor,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
      ],
    );
  }

  Widget _avisoDeHonestidade(ResumoPainel r) {
    final partes = <String>[
      if (r.lotesSemCusto > 0)
        '${r.lotesSemCusto} lote(s) sem preço de custo não entram no valor '
            'investido',
      if (r.lotesSemPrecoVenda > 0)
        '${r.lotesSemPrecoVenda} lote(s) sem preço de venda não entram no '
            'cálculo de margem',
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: Colors.grey.shade700),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              // Mostrar que o número está incompleto, em vez de exibir um
              // total parcial como se fosse completo.
              '${partes.join('. ')}. Cadastre os preços na entrada pra '
              'deixar os números completos.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _secaoRuptura() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Abaixo do estoque mínimo',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              'Produto que acabou é venda perdida, do mesmo jeito que '
              'produto vencido é dinheiro no lixo.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 12),
            ..._ruptura.map(
              (p) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  p.acabou ? Icons.error : Icons.trending_down,
                  color: p.acabou ? Colors.red.shade700 : Colors.amber.shade800,
                ),
                title: Text(p.produtoNome),
                subtitle: Text(
                  p.acabou
                      ? 'Acabou — mínimo é '
                          '${quantidadeComUnidade(p.estoqueMinimo, p.unidadeMedida)}'
                      : 'Tem ${quantidadeComUnidade(p.estoqueAtual, p.unidadeMedida)}'
                          ' — mínimo é ${quantidade(p.estoqueMinimo)}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cartao({
    required String titulo,
    required String valor,
    required String legenda,
    required MaterialColor cor,
    required IconData icone,
  }) {
    return Card(
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: cor.withValues(alpha: 0.12),
              child: Icon(icone, color: cor.shade700, size: 26),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    valor,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: cor.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(legenda, style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
