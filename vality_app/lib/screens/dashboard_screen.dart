import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../models/produto.dart';
import '../services/api_service.dart';
import '../theme/cores_estado.dart';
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
            estado: context.estados.vencido,
            icone: Icons.money_off,
          ),
          const SizedBox(height: 12),
          _cartao(
            titulo: 'Total investido em estoque',
            valor: moeda(r.valorEmEstoque),
            legenda: 'Valor de custo da mercadoria em estoque',
            estado: ParDeCor(
              fundo: context.cores.primaryContainer,
              conteudo: context.cores.onPrimaryContainer,
              borda: context.cores.outlineVariant,
            ),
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
    final estado = context.estados.atencao;

    return Card(
      color: estado.fundo,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: estado.borda),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: estado.conteudo),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Em risco nos próximos ${r.janelaDias} dias',
                    style: context.textos.titleSmall
                        ?.copyWith(color: estado.conteudo),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              moeda(r.margemEmRisco),
              style: context.textos.displaySmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: estado.conteudo,
              ),
            ),
            Text(
              'de margem que se perde se nada for feito',
              style: context.textos.bodyMedium?.copyWith(
                color: estado.conteudo,
              ),
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: estado.borda),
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
    final estado = context.estados.atencao;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          rotulo,
          style: context.textos.bodySmall?.copyWith(
            color: estado.conteudo.withValues(alpha: 0.8),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          valor,
          style: context.textos.titleSmall?.copyWith(color: estado.conteudo),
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
        color: context.cores.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: context.cores.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              // Mostrar que o número está incompleto, em vez de exibir um
              // total parcial como se fosse completo.
              '${partes.join('. ')}. Cadastre os preços na entrada pra '
              'deixar os números completos.',
              style: context.textos.bodySmall?.copyWith(
                color: context.cores.onSurfaceVariant,
              ),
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
              style: context.textos.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              'Produto que acabou é venda perdida, do mesmo jeito que '
              'produto vencido é dinheiro no lixo.',
              style: context.textos.bodySmall?.copyWith(
                color: context.cores.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            ..._ruptura.map(
              (p) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  p.acabou ? Icons.error : Icons.trending_down,
                  color: p.acabou
                      ? context.estados.vencido.conteudo
                      : context.estados.atencao.conteudo,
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
    required ParDeCor estado,
    required IconData icone,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: estado.fundo,
                shape: BoxShape.circle,
              ),
              child: Icon(icone, color: estado.conteudo, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: context.textos.bodySmall?.copyWith(
                      color: context.cores.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // O número é o que a pessoa veio ver: ele leva a cor
                  // do estado, e o resto do cartão fica em texto neutro.
                  Text(
                    valor,
                    style: context.textos.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: estado.conteudo,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(legenda, style: context.textos.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
