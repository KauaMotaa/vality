import 'package:flutter/material.dart';

import '../services/api_service.dart';
import 'dashboard_screen.dart';
import 'notas_screen.dart';
import 'produtos_screen.dart';
import 'produtos_vencendo_screen.dart';

/// Casca do app com a navegação principal.
///
/// Quatro abas: o que precisa de atenção (Vencendo), o catálogo com
/// cadastro e entrada (Produtos), as notas de entrada importadas
/// (Notas) e os números (Painel). Assim a barra de cima fica limpa e
/// cada tela cuida de uma coisa só.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _aba = 0;

  // chaves pra conseguir mandar cada aba recarregar quando necessário
  final _chaveVencendo = GlobalKey<ProdutosVencendoScreenState>();
  final _chaveProdutos = GlobalKey<ProdutosScreenState>();
  final _chaveNotas = GlobalKey<NotasScreenState>();
  final _chavePainel = GlobalKey<DashboardScreenState>();

  /// Quantas notas de entrada esperam conferência. Vai no badge da aba
  /// porque é trabalho pendente que a pessoa não tem como adivinhar que
  /// existe — a nota é importada no PC e conferida aqui.
  int _notasPendentes = 0;

  late final List<Widget> _telas = [
    ProdutosVencendoScreen(key: _chaveVencendo),
    ProdutosScreen(key: _chaveProdutos),
    NotasScreen(key: _chaveNotas, aoMudarPendencias: _atualizarBadge),
    DashboardScreen(key: _chavePainel),
  ];

  @override
  void initState() {
    super.initState();
    _contarNotasPendentes();
  }

  Future<void> _contarNotasPendentes() async {
    try {
      final notas = await ApiService().listarNotas();
      if (!mounted) return;
      setState(() => _notasPendentes = notas.length);
    } catch (_) {
      // sem conexão: o badge simplesmente não aparece
    }
  }

  void _atualizarBadge(int quantas) {
    if (!mounted) return;
    setState(() => _notasPendentes = quantas);
  }

  void _trocarAba(int i) {
    setState(() => _aba = i);
    // ao voltar pra uma aba, atualiza os dados
    switch (i) {
      case 0:
        _chaveVencendo.currentState?.recarregar();
      case 1:
        _chaveProdutos.currentState?.recarregar();
      case 2:
        _chaveNotas.currentState?.recarregar();
      case 3:
        _chavePainel.currentState?.recarregar();
    }
    if (i != 2) _contarNotasPendentes();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _aba, children: _telas),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _aba,
        onDestinationSelected: _trocarAba,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.warning_amber_outlined),
            selectedIcon: Icon(Icons.warning_amber_rounded),
            label: 'Vencendo',
          ),
          const NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Produtos',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _notasPendentes > 0,
              label: Text('$_notasPendentes'),
              child: const Icon(Icons.receipt_long_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: _notasPendentes > 0,
              label: Text('$_notasPendentes'),
              child: const Icon(Icons.receipt_long),
            ),
            label: 'Notas',
          ),
          const NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights),
            label: 'Painel',
          ),
        ],
      ),
    );
  }
}
