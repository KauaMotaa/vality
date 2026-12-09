import 'dart:async';

import 'package:flutter/material.dart';

import '../models/produto.dart';
import '../services/api_service.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';
import '../widgets/estado_vazio.dart';
import 'detalhe_produto_screen.dart';
import 'nova_entrada_screen.dart';
import 'scanner_screen.dart';

/// Catálogo: busca, cadastro e entrada de mercadoria.
class ProdutosScreen extends StatefulWidget {
  const ProdutosScreen({super.key});

  @override
  State<ProdutosScreen> createState() => ProdutosScreenState();
}

class ProdutosScreenState extends State<ProdutosScreen> {
  final ApiService _api = ApiService();
  final _buscaCtrl = TextEditingController();

  bool _carregando = true;
  Object? _erro;
  List<Produto> _produtos = [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _buscaCtrl.dispose();
    super.dispose();
  }

  void recarregar() => _carregar();

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      // A busca vai pro servidor (`?busca=`), não é filtro em memória: o
      // catálogo cresce e baixar tudo a cada tecla não se sustenta.
      final produtos = await _api.listarProdutos(
        busca: _buscaCtrl.text.trim().isEmpty ? null : _buscaCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _produtos = produtos;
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

  /// Espera a pessoa parar de digitar antes de consultar.
  void _buscarComAtraso(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _carregar);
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

  Future<void> _novaEntrada({String? codigoBarras}) async {
    final criou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NovaEntradaScreen(codigoBarrasInicial: codigoBarras),
      ),
    );
    if (criou == true) _carregar();
  }

  Future<void> _abrir(Produto produto) async {
    final mudou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => DetalheProdutoScreen(produto: produto)),
    );
    if (mudou == true) _carregar();
  }

  Future<void> _bipar() async {
    final codigo = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    if (codigo == null || !mounted) return;
    _buscaCtrl.text = codigo;
    await _carregar();

    if (!mounted) return;
    final exato = _produtos.where((p) => p.codigoBarras == codigo).toList();
    if (exato.length == 1) {
      _abrir(exato.first);
    } else if (exato.isEmpty) {
      // Em vez de só avisar que não existe, já abre o cadastro com o
      // código preenchido: era aqui que a pessoa tinha que digitar os
      // 13 dígitos na mão depois de bipar.
      _avisar('Código novo — abrindo o cadastro.');
      _novaEntrada(codigoBarras: codigo);
    }
  }

  /// Corrige nome, categoria, unidade e estoque mínimo.
  Future<void> _editar(Produto produto) async {
    final nomeCtrl = TextEditingController(text: produto.nome);
    final categoriaCtrl = TextEditingController(text: produto.categoria ?? '');
    final minimoCtrl =
        TextEditingController(text: quantidade(produto.estoqueMinimo));
    var unidade = produto.unidadeMedida;
    final formKey = GlobalKey<FormState>();

    final salvar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Editar produto'),
        content: StatefulBuilder(
          builder: (ctx, setStateDialogo) => Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nomeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nome *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Informe o nome'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: categoriaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Categoria',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: unidade,
                    decoration: const InputDecoration(
                      labelText: 'Unidade',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'un', child: Text('Unidade')),
                      DropdownMenuItem(value: 'kg', child: Text('Quilo')),
                      DropdownMenuItem(value: 'l', child: Text('Litro')),
                      DropdownMenuItem(value: 'cx', child: Text('Caixa')),
                    ],
                    onChanged: (v) =>
                        setStateDialogo(() => unidade = v ?? 'un'),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: minimoCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Estoque mínimo',
                      border: OutlineInputBorder(),
                      helperText: '0 = não controlar ruptura deste item',
                      helperMaxLines: 2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );

    if (salvar != true) return;

    try {
      await _api.atualizarProduto(
        produto.id,
        nome: nomeCtrl.text.trim(),
        categoria: categoriaCtrl.text.trim(),
        unidadeMedida: unidade,
        estoqueMinimo:
            double.tryParse(minimoCtrl.text.trim().replaceAll(',', '.')) ?? 0,
      );
      _avisar('Produto atualizado.');
      _carregar();
    } catch (e) {
      _avisar('$e', erro: true);
    }
  }

  Future<void> _excluir(Produto produto) async {
    final emEstoque = await _tentarExcluir(produto, forcar: false);
    if (emEstoque == null || !mounted) return;

    final insistir = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Produto com estoque'),
        content: Text(
          '"${produto.nome}" ainda tem ${quantidade(emEstoque)} '
          '${produto.unidadeMedida} em estoque.\n\n'
          'Excluir de qualquer jeito? O produto sai das listas, mas o '
          'histórico de movimentações continua no sistema — o painel não '
          'perde nada.',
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
    if (insistir != true) return;

    await _tentarExcluir(produto, forcar: true);
  }

  /// Devolve a quantidade em estoque quando o backend recusa (409), ou
  /// `null` quando excluiu.
  Future<double?> _tentarExcluir(Produto produto,
      {required bool forcar}) async {
    try {
      final emEstoque = await _api.excluirProduto(produto.id, forcar: forcar);
      if (emEstoque == null) {
        _avisar('Produto excluído. O histórico dele continua no sistema.');
        _carregar();
        return null;
      }
      return emEstoque;
    } catch (e) {
      _avisar('$e', erro: true);
      return null;
    }
  }

  // ------------------------------------------------------------ build ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Produtos'),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_scanner),
            tooltip: 'Bipar código',
            onPressed: _bipar,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: TextField(
              controller: _buscaCtrl,
              onChanged: _buscarComAtraso,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Buscar por nome ou código de barras',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                suffixIcon: _buscaCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _buscaCtrl.clear();
                          _carregar();
                        },
                      ),
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _novaEntrada,
        icon: const Icon(Icons.add),
        label: const Text('Nova entrada'),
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
    if (_produtos.isEmpty) {
      final buscando = _buscaCtrl.text.trim().isNotEmpty;
      return EstadoVazio(
        icone: buscando ? Icons.search_off : Icons.inventory_2_outlined,
        titulo: buscando ? 'Nada encontrado' : 'Catálogo vazio',
        descricao: buscando
            ? 'Nenhum produto com "${_buscaCtrl.text.trim()}".'
            : 'Toque em "Nova entrada" pra cadastrar o primeiro produto '
                'e registrar a mercadoria que chegou.',
      );
    }

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView.separated(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: _produtos.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final p = _produtos[i];
          return ListTile(
            title: Text(p.nome),
            subtitle: Text(
              [
                if (p.categoria != null && p.categoria!.isNotEmpty)
                  p.categoria!,
                if (p.codigoBarras != null) p.codigoBarras!,
                if (p.estoqueMinimo > 0)
                  'mín. ${quantidadeComUnidade(p.estoqueMinimo, p.unidadeMedida)}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _abrir(p),
            trailing: PopupMenuButton<String>(
              onSelected: (acao) {
                switch (acao) {
                  case 'editar':
                    _editar(p);
                  case 'excluir':
                    _excluir(p);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'editar',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Editar'),
                  ),
                ),
                PopupMenuItem(
                  value: 'excluir',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_outline),
                    title: Text('Excluir'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
