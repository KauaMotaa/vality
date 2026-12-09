import 'package:flutter/material.dart';

import '../models/produto.dart';
import '../services/api_service.dart';
import '../services/notificacao_service.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';
import 'scanner_screen.dart';

/// Registra entrada de mercadoria: escolhe um produto existente ou
/// cadastra um novo, e cria o lote com a data de validade.
///
/// Mudou em relação à primeira versão:
///
/// * **Quantidade decimal.** `int.parse` recusava "1,5" — e queijo,
///   frios e hortifruti entram a granel.
/// * **Preço de venda.** Sem ele o painel só sabe dizer quanto custou o
///   que venceu, nunca quanto se deixou de ganhar.
/// * **Reagenda os avisos ao salvar.** Antes, um lote cadastrado hoje
///   com validade pra semana que vem só entrava no aviso na próxima vez
///   que alguém abrisse a aba "Vencendo".
class NovaEntradaScreen extends StatefulWidget {
  const NovaEntradaScreen({super.key, this.codigoBarrasInicial});

  /// Preenchido quando a tela foi aberta a partir de um código bipado
  /// que não existe no catálogo.
  final String? codigoBarrasInicial;

  @override
  State<NovaEntradaScreen> createState() => _NovaEntradaScreenState();
}

class _NovaEntradaScreenState extends State<NovaEntradaScreen> {
  final ApiService _api = ApiService();
  final _formKey = GlobalKey<FormState>();

  bool _carregandoProdutos = true;
  bool _salvando = false;
  Object? _erro;

  List<Produto> _produtos = [];

  bool _produtoNovo = true;
  Produto? _produtoSelecionado;

  final _nomeCtrl = TextEditingController();
  final _codigoBarrasCtrl = TextEditingController();
  final _categoriaCtrl = TextEditingController();
  final _quantidadeCtrl = TextEditingController();
  final _fornecedorCtrl = TextEditingController();
  final _precoCustoCtrl = TextEditingController();
  final _precoVendaCtrl = TextEditingController();

  String _unidade = 'un';
  DateTime? _dataValidade;

  /// Unidade que vale pros rótulos: do produto escolhido, ou a que está
  /// sendo cadastrada agora.
  String get _unidadeAtiva =>
      _produtoNovo ? _unidade : (_produtoSelecionado?.unidadeMedida ?? 'un');

  @override
  void initState() {
    super.initState();
    if (widget.codigoBarrasInicial != null) {
      _codigoBarrasCtrl.text = widget.codigoBarrasInicial!;
    }
    _carregarProdutos();
  }

  @override
  void dispose() {
    _nomeCtrl.dispose();
    _codigoBarrasCtrl.dispose();
    _categoriaCtrl.dispose();
    _quantidadeCtrl.dispose();
    _fornecedorCtrl.dispose();
    _precoCustoCtrl.dispose();
    _precoVendaCtrl.dispose();
    super.dispose();
  }

  Future<void> _carregarProdutos() async {
    setState(() {
      _carregandoProdutos = true;
      _erro = null;
    });
    try {
      final produtos = await _api.listarProdutos();
      if (!mounted) return;
      setState(() {
        _produtos = produtos;
        // Um código bipado que não existe já indica produto novo.
        _produtoNovo = produtos.isEmpty || widget.codigoBarrasInicial != null;
        _carregandoProdutos = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _erro = e;
        _carregandoProdutos = false;
      });
    }
  }

  Future<void> _escolherData() async {
    final hoje = DateTime.now();
    final escolhida = await showDatePicker(
      context: context,
      initialDate: _dataValidade ?? hoje.add(const Duration(days: 14)),
      firstDate: hoje.subtract(const Duration(days: 365)),
      lastDate: hoje.add(const Duration(days: 365 * 5)),
      helpText: 'Data de validade',
      cancelText: 'Cancelar',
      confirmText: 'Confirmar',
      fieldLabelText: 'Digite a data',
      fieldHintText: 'dd/mm/aaaa',
    );
    if (escolhida != null) {
      setState(() => _dataValidade = escolhida);
    }
  }

  double? _numero(TextEditingController ctrl) {
    final texto = ctrl.text.trim().replaceAll(',', '.');
    if (texto.isEmpty) return null;
    return double.tryParse(texto);
  }

  Future<void> _salvar() async {
    if (!_formKey.currentState!.validate()) return;
    if (_dataValidade == null) {
      _mostrarMsg('Escolha a data de validade.');
      return;
    }

    setState(() => _salvando = true);
    try {
      final int produtoId;
      final String nomeSalvo;

      if (_produtoNovo) {
        final novo = await _api.criarProduto(
          nome: _nomeCtrl.text.trim(),
          codigoBarras: _codigoBarrasCtrl.text.trim().isEmpty
              ? null
              : _codigoBarrasCtrl.text.trim(),
          categoria: _categoriaCtrl.text.trim().isEmpty
              ? null
              : _categoriaCtrl.text.trim(),
          unidadeMedida: _unidade,
        );
        produtoId = novo.id;
        nomeSalvo = novo.nome;
      } else {
        produtoId = _produtoSelecionado!.id;
        nomeSalvo = _produtoSelecionado!.nome;
      }

      final qtd = _numero(_quantidadeCtrl)!;

      await _api.criarLote(
        produtoId: produtoId,
        quantidade: qtd,
        dataValidade: _dataValidade!,
        fornecedor: _fornecedorCtrl.text.trim().isEmpty
            ? null
            : _fornecedorCtrl.text.trim(),
        precoCusto: _numero(_precoCustoCtrl),
        precoVenda: _numero(_precoVendaCtrl),
      );

      // O lote novo pode já estar dentro da janela de aviso.
      ReagendarAoMudar.dispare();

      if (!mounted) return;
      await _mostrarSucesso(nomeSalvo, qtd);
    } catch (e) {
      _mostrarMsg('$e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  /// Confirmação visual clara de que deu certo — sem isso fica aquela
  /// dúvida de "será que salvou?", principalmente quando o produto não
  /// aparece na lista de vencendo por estar longe do vencimento.
  Future<void> _mostrarSucesso(String nomeProduto, double qtd) async {
    final maisUm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.check_circle,
          color: ctx.estados.positivo.conteudo,
          size: 48,
        ),
        title: const Text('Entrada registrada!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              nomeProduto,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(quantidadeComUnidade(qtd, _unidadeAtiva)),
            Text('Validade: ${dataBr(_dataValidade!)}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cadastrar outro'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Concluir'),
          ),
        ],
      ),
    );

    if (!mounted) return;

    if (maisUm == true) {
      // Limpa só o que muda de item pra item. Fornecedor e validade
      // costumam repetir na mesma nota, então ficam.
      _nomeCtrl.clear();
      _codigoBarrasCtrl.clear();
      _categoriaCtrl.clear();
      _quantidadeCtrl.clear();
      _precoCustoCtrl.clear();
      _precoVendaCtrl.clear();
      setState(() => _produtoSelecionado = null);
      _carregarProdutos();
    } else {
      Navigator.pop(context, true);
    }
  }

  void _mostrarMsg(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  Future<void> _escanear() async {
    final codigo = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    if (codigo == null || !mounted) return;

    final achados = _produtos.where((p) => p.codigoBarras == codigo).toList();

    if (achados.isNotEmpty) {
      final existente = achados.first;
      setState(() {
        _produtoNovo = false;
        _produtoSelecionado = existente;
      });
      _mostrarMsg('Produto reconhecido: ${existente.nome}');
    } else {
      setState(() {
        _produtoNovo = true;
        _codigoBarrasCtrl.text = codigo;
      });
      _mostrarMsg('Código novo. Preencha o nome pra cadastrar.');
    }
  }

  // ------------------------------------------------------------ build ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nova entrada'),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: _escanear,
            tooltip: 'Escanear código de barras',
          ),
        ],
      ),
      body: _carregandoProdutos
          ? const Center(child: CircularProgressIndicator())
          : _erro != null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('$_erro', textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _carregarProdutos,
                          child: const Text('Tentar de novo'),
                        ),
                      ],
                    ),
                  ),
                )
              : _construirFormulario(),
    );
  }

  Widget _construirFormulario() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_produtos.isNotEmpty)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Já cadastrado')),
                  ButtonSegment(value: true, label: Text('Produto novo')),
                ],
                selected: {_produtoNovo},
                onSelectionChanged: (s) =>
                    setState(() => _produtoNovo = s.first),
              ),
            const SizedBox(height: 16),
            if (_produtoNovo) ..._camposProdutoNovo() else _dropdownProdutos(),
            const Divider(height: 32),
            Text(
              'Dados do lote',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _quantidadeCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Quantidade *',
                border: const OutlineInputBorder(),
                suffixText: _unidadeAtiva,
                helperText: _unidadeAtiva == 'un'
                    ? null
                    : 'Aceita decimal: 1,5 por exemplo',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) {
                  return 'Informe a quantidade';
                }
                final n = double.tryParse(v.trim().replaceAll(',', '.'));
                if (n == null) return 'Use números, ex: 1,5';
                if (n <= 0) return 'A quantidade tem que ser maior que zero';
                return null;
              },
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: _escolherData,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Validade *',
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.calendar_today),
                  helperText: _dataValidade == null
                      ? 'Formato dia/mês/ano'
                      : situacaoValidade(
                          _dataValidade!.difference(_soHoje()).inDays,
                        ),
                ),
                child: Text(
                  _dataValidade == null
                      ? 'Toque pra escolher'
                      : dataBr(_dataValidade!),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _fornecedorCtrl,
              decoration: const InputDecoration(
                labelText: 'Fornecedor',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _precoCustoCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Custo',
                      prefixText: 'R\$ ',
                      border: OutlineInputBorder(),
                      hintText: '4,50',
                      helperText: 'Por unidade',
                    ),
                    validator: _validarPreco,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _precoVendaCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Venda',
                      prefixText: 'R\$ ',
                      border: OutlineInputBorder(),
                      hintText: '7,90',
                      helperText: 'Pra calcular a margem',
                      helperMaxLines: 2,
                    ),
                    validator: _validarPreco,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              // Dizer o porquê, em vez de só marcar o campo como opcional:
              // é a diferença entre o painel saber "perdi R$ 40 de custo" e
              // "deixei de ganhar R$ 70".
              'Os dois preços são opcionais, mas sem eles o painel não '
              'consegue dizer quanto dinheiro o vencimento levou.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _salvando ? null : _salvar,
              icon: _salvando
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              label: Text(_salvando ? 'Salvando...' : 'Registrar entrada'),
            ),
          ],
        ),
      ),
    );
  }

  DateTime _soHoje() {
    final agora = DateTime.now();
    return DateTime(agora.year, agora.month, agora.day);
  }

  String? _validarPreco(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final n = double.tryParse(v.trim().replaceAll(',', '.'));
    if (n == null) return 'Use números, ex: 4,50';
    if (n < 0) return 'Preço não pode ser negativo';
    return null;
  }

  List<Widget> _camposProdutoNovo() {
    return [
      TextFormField(
        controller: _nomeCtrl,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Nome do produto *',
          border: OutlineInputBorder(),
        ),
        validator: (v) {
          if (_produtoNovo && (v == null || v.trim().isEmpty)) {
            return 'Informe o nome do produto';
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _codigoBarrasCtrl,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'Código de barras',
          border: OutlineInputBorder(),
          hintText: 'Toque no ícone acima pra ler pela câmera',
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: TextFormField(
              controller: _categoriaCtrl,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Categoria',
                border: OutlineInputBorder(),
                hintText: 'Frios, bebidas...',
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _unidade,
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
              onChanged: (v) => setState(() => _unidade = v ?? 'un'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _dropdownProdutos() {
    return DropdownButtonFormField<Produto>(
      initialValue: _produtoSelecionado,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Produto *',
        border: OutlineInputBorder(),
      ),
      items: _produtos
          .map(
            (p) => DropdownMenuItem(
              value: p,
              child: Text(p.nome, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (p) => setState(() => _produtoSelecionado = p),
      validator: (v) {
        if (!_produtoNovo && v == null) return 'Escolha um produto';
        return null;
      },
    );
  }
}
