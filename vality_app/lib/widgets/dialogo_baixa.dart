import 'package:flutter/material.dart';

import '../models/lote.dart';
import '../theme/cores_estado.dart';
import '../utils/formato.dart';

/// Resultado da conversa de baixa.
class Baixa {
  final double quantidade;
  final String tipo; // 'saida_venda' | 'saida_perda'

  const Baixa({required this.quantidade, required this.tipo});

  bool get ehPerda => tipo == 'saida_perda';
}

/// Pergunta **quanto** dar de baixa, não só se dá.
///
/// Este widget existe por causa do furo funcional nº 1 da versão
/// anterior: as duas telas mandavam sempre `lote.quantidadeAtual`. Vendeu
/// 3 dos 12 iogurtes? Não tinha como registrar. O saldo do sistema
/// descolava da prateleira e o painel financeiro passava a mentir.
///
/// O caminho rápido continua rápido: "Tudo" já vem selecionado, então
/// quem vai dar baixa total toca em Confirmar e segue. Quem precisa de
/// parcial digita.
Future<Baixa?> perguntarBaixa(
  BuildContext context, {
  required Lote lote,
  required String tipo,
}) {
  return showDialog<Baixa>(
    context: context,
    builder: (_) => _DialogoBaixa(lote: lote, tipo: tipo),
  );
}

class _DialogoBaixa extends StatefulWidget {
  const _DialogoBaixa({required this.lote, required this.tipo});

  final Lote lote;
  final String tipo;

  @override
  State<_DialogoBaixa> createState() => _DialogoBaixaState();
}

class _DialogoBaixaState extends State<_DialogoBaixa> {
  late final TextEditingController _ctrl;
  final _formKey = GlobalKey<FormState>();
  bool _tudo = true;

  bool get _ehPerda => widget.tipo == 'saida_perda';
  double get _saldo => widget.lote.quantidadeAtual;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: quantidade(_saldo));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double? get _digitado =>
      double.tryParse(_ctrl.text.trim().replaceAll(',', '.'));

  void _confirmar() {
    final valor = _tudo ? _saldo : _digitado;
    if (!_tudo && !_formKey.currentState!.validate()) return;
    if (valor == null || valor <= 0) return;
    Navigator.pop(context, Baixa(quantidade: valor, tipo: widget.tipo));
  }

  @override
  Widget build(BuildContext context) {
    final nome = widget.lote.nomeOuPlaceholder;
    final unidade = widget.lote.unidadeMedida;

    return AlertDialog(
      icon: Icon(
        _ehPerda ? Icons.delete_outline : Icons.point_of_sale,
        color: _ehPerda
            ? context.estados.vencido.conteudo
            : context.estados.positivo.conteudo,
        size: 40,
      ),
      title: Text(_ehPerda ? 'Registrar perda' : 'Registrar venda'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              nome,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              'Em estoque: ${quantidadeComUnidade(_saldo, unidade)}',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  label: Text('Tudo (${quantidade(_saldo)})'),
                ),
                const ButtonSegment(value: false, label: Text('Parte')),
              ],
              selected: {_tudo},
              onSelectionChanged: (s) {
                setState(() {
                  _tudo = s.first;
                  if (_tudo) _ctrl.text = quantidade(_saldo);
                });
              },
            ),
            if (!_tudo) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _ctrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Quantidade',
                  border: const OutlineInputBorder(),
                  suffixText: unidade,
                  helperText: 'Pode usar vírgula: 1,5',
                ),
                validator: (v) {
                  final n = double.tryParse(
                    (v ?? '').trim().replaceAll(',', '.'),
                  );
                  if (n == null) return 'Quantidade inválida';
                  if (n <= 0) return 'Precisa ser maior que zero';
                  if (n > _saldo) {
                    return 'O lote só tem ${quantidade(_saldo)}';
                  }
                  return null;
                },
              ),
            ],
            if (_ehPerda) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.estados.vencido.fundo,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'O valor vai entrar como prejuízo no painel.',
                  style: context.textos.bodySmall
                      ?.copyWith(color: context.estados.vencido.conteudo),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: _ehPerda
              ? FilledButton.styleFrom(
                  backgroundColor: context.cores.error,
                  foregroundColor: context.cores.onError,
                )
              : null,
          onPressed: _confirmar,
          child: const Text('Confirmar'),
        ),
      ],
    );
  }
}

/// Conversa de contagem de inventário: "contei e tem 7".
///
/// Separada da baixa porque a intenção é outra. Lançar contagem como
/// venda inventaria faturamento que não houve e contamina o relatório
/// de perdas.
Future<double?> perguntarContagem(
  BuildContext context, {
  required Lote lote,
}) {
  final ctrl = TextEditingController(text: quantidade(lote.quantidadeAtual));
  final formKey = GlobalKey<FormState>();

  return showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.fact_check_outlined, size: 40),
      title: const Text('Contagem de inventário'),
      content: Form(
        key: formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lote.nomeOuPlaceholder,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'O sistema diz: '
              '${quantidadeComUnidade(lote.quantidadeAtual, lote.unidadeMedida)}',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: ctrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Quanto tem de verdade',
                border: const OutlineInputBorder(),
                suffixText: lote.unidadeMedida,
              ),
              validator: (v) {
                final n =
                    double.tryParse((v ?? '').trim().replaceAll(',', '.'));
                if (n == null) return 'Quantidade inválida';
                if (n < 0) return 'Não pode ser negativo';
                return null;
              },
            ),
            const SizedBox(height: 12),
            Text(
              'A diferença fica registrada como ajuste, não como venda.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (!formKey.currentState!.validate()) return;
            Navigator.pop(
              ctx,
              double.parse(ctrl.text.trim().replaceAll(',', '.')),
            );
          },
          child: const Text('Confirmar'),
        ),
      ],
    ),
  );
}
