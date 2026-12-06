import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../models/nota_entrada.dart';
import '../services/api_service.dart';
import '../utils/formato.dart';
import '../widgets/estado_vazio.dart';
import 'conferir_nota_screen.dart';

/// Notas de entrada importadas do XML da NF-e, esperando conferência.
///
/// **O fluxo e por que ele é dividido assim.** O XML chega por e-mail no
/// PC da loja, e é lá que ele é importado (pela página
/// `http://IP:8000/importar`, que é só arrastar o arquivo). Aqui no
/// celular a pessoa faz a parte que só dá pra fazer com a mercadoria na
/// mão: ler a validade impressa em cada embalagem.
///
/// Importar não toca no estoque. Isso é de propósito: a nota é a
/// intenção do fornecedor, não o que chegou na caixa. Divergência de
/// quantidade acontece, e lançar direto criaria estoque que não existe.
class NotasScreen extends StatefulWidget {
  const NotasScreen({super.key, this.aoMudarPendencias});

  /// Avisa a HomeScreen pra atualizar o badge da aba.
  final void Function(int quantas)? aoMudarPendencias;

  @override
  State<NotasScreen> createState() => NotasScreenState();
}

class NotasScreenState extends State<NotasScreen> {
  final ApiService _api = ApiService();

  bool _carregando = true;
  Object? _erro;
  List<NotaEntrada> _notas = [];
  bool _mostrarConfirmadas = false;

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
      final notas =
          await _api.listarNotas(apenasPendentes: !_mostrarConfirmadas);
      if (!mounted) return;
      setState(() {
        _notas = notas;
        _carregando = false;
      });
      if (!_mostrarConfirmadas) {
        widget.aoMudarPendencias?.call(notas.length);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _erro = e;
        _carregando = false;
      });
    }
  }

  Future<void> _abrir(NotaEntrada nota) async {
    final mudou = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ConferirNotaScreen(notaId: nota.id)),
    );
    if (mudou == true) _carregar();
  }

  Future<void> _descartar(NotaEntrada nota) async {
    final confirmou = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Descartar nota'),
        content: Text(
          'Descartar ${nota.titulo}?\n\n'
          'Isso só joga fora o rascunho — nada que já foi lançado no '
          'estoque é afetado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    if (confirmou != true) return;

    try {
      await _api.descartarNota(nota.id);
      _carregar();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: Colors.red.shade700),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notas de entrada'),
        actions: [
          IconButton(
            icon: Icon(
              _mostrarConfirmadas ? Icons.filter_alt_off : Icons.filter_alt,
            ),
            tooltip:
                _mostrarConfirmadas ? 'Mostrar só pendentes' : 'Mostrar todas',
            onPressed: () {
              setState(() => _mostrarConfirmadas = !_mostrarConfirmadas);
              _carregar();
            },
          ),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Como importar',
            onPressed: _explicarImportacao,
          ),
        ],
      ),
      body: _corpo(),
    );
  }

  void _explicarImportacao() {
    final endereco = '${ApiConfig.baseUrl}/importar';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.upload_file, size: 40),
        title: const Text('Como importar uma nota'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('No PC da loja, abra no navegador:'),
            const SizedBox(height: 8),
            SelectableText(
              endereco,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Arraste pra lá o XML que o fornecedor mandou por e-mail. '
              'A nota aparece aqui na hora, com produto, quantidade e '
              'custo já preenchidos.\n\n'
              'Aí você só anda com o celular conferindo as validades nas '
              'embalagens.',
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendi'),
          ),
        ],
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
    if (_notas.isEmpty) {
      return RefreshIndicator(
        onRefresh: _carregar,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.65,
              child: EstadoVazio(
                icone: Icons.receipt_long_outlined,
                titulo: _mostrarConfirmadas
                    ? 'Nenhuma nota importada'
                    : 'Nenhuma nota esperando',
                descricao: 'Importe o XML da NF-e no PC pra a mercadoria '
                    'entrar sem digitação — só faltará conferir as '
                    'validades.',
                acao: OutlinedButton.icon(
                  onPressed: _explicarImportacao,
                  icon: const Icon(Icons.help_outline),
                  label: const Text('Como importar'),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _carregar,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _notas.length,
        itemBuilder: (_, i) => _cartao(_notas[i]),
      ),
    );
  }

  Widget _cartao(NotaEntrada nota) {
    final pendentes = nota.pendentes.length;
    final prontos = nota.itens.where((i) => i.prontoParaLancar).length;
    final lancados = nota.lancados.length;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => _abrir(nota),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    nota.confirmada
                        ? Icons.check_circle
                        : Icons.pending_actions,
                    color: nota.confirmada
                        ? Colors.green.shade600
                        : Colors.orange.shade700,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          nota.titulo,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          nota.subtitulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!nota.confirmada && lancados == 0)
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 20),
                      tooltip: 'Descartar',
                      onPressed: () => _descartar(nota),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (pendentes > 0)
                    _etiqueta(
                      '$pendentes sem validade',
                      Colors.orange,
                      Icons.event_busy,
                    ),
                  if (prontos > 0)
                    _etiqueta(
                      '$prontos pronto(s)',
                      Colors.blue,
                      Icons.task_alt,
                    ),
                  if (lancados > 0)
                    _etiqueta(
                      '$lancados lançado(s)',
                      Colors.green,
                      Icons.inventory_2_outlined,
                    ),
                  if (nota.dataEmissao != null)
                    _etiqueta(
                      dataBr(nota.dataEmissao!),
                      Colors.grey,
                      Icons.calendar_today,
                    ),
                  if (nota.valorTotal != null)
                    _etiqueta(
                      moeda(nota.valorTotal),
                      Colors.teal,
                      Icons.attach_money,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _etiqueta(String texto, MaterialColor cor, IconData icone) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cor.shade50,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cor.shade200),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icone, size: 13, color: cor.shade700),
          const SizedBox(width: 4),
          Text(
            texto,
            style: TextStyle(fontSize: 11, color: cor.shade900),
          ),
        ],
      ),
    );
  }
}
