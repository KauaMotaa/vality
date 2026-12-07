import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../theme/cores_estado.dart';

/// Tela de erro que diz **o que fazer**, não só que deu erro.
///
/// Antes toda falha virava `Center(child: Text('Erro: $e'))` com o
/// `toString()` de uma Exception — texto de programador numa tela que
/// quem usa é uma funcionária do mercado. Pior: falta de token, servidor
/// desligado e erro de regra apareciam exatamente iguais.
class CartaoDeErro extends StatelessWidget {
  const CartaoDeErro({
    super.key,
    required this.erro,
    required this.aoTentarDeNovo,
    this.aoAbrirConfiguracoes,
  });

  final Object erro;
  final VoidCallback aoTentarDeNovo;
  final VoidCallback? aoAbrirConfiguracoes;

  bool get _ehAutorizacao =>
      erro is ApiException && (erro as ApiException).semAutorizacao;
  bool get _ehConexao => erro is SemConexaoException;

  IconData get _icone {
    if (_ehAutorizacao) return Icons.key_off_outlined;
    if (_ehConexao) return Icons.wifi_off_rounded;
    return Icons.error_outline;
  }

  String get _titulo {
    if (_ehAutorizacao) return 'Token de acesso';
    if (_ehConexao) return 'Sem conexão com o servidor';
    return 'Não consegui carregar';
  }

  @override
  Widget build(BuildContext context) {
    final mostrarConfig =
        aoAbrirConfiguracoes != null && (_ehAutorizacao || _ehConexao);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_icone, size: 56, color: context.cores.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              _titulo,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '$erro',
              textAlign: TextAlign.center,
              style: context.textos.bodyMedium
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: aoTentarDeNovo,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Tentar de novo'),
                ),
                if (mostrarConfig)
                  OutlinedButton.icon(
                    onPressed: aoAbrirConfiguracoes,
                    icon: const Icon(Icons.settings),
                    label: const Text('Configurações'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Lista vazia com explicação e, quando faz sentido, um atalho de ação.
class EstadoVazio extends StatelessWidget {
  const EstadoVazio({
    super.key,
    required this.icone,
    required this.titulo,
    this.descricao,
    this.acao,
  });

  final IconData icone;
  final String titulo;
  final String? descricao;
  final Widget? acao;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icone,
              size: 64,
              color: context.cores.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              titulo,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (descricao != null) ...[
              const SizedBox(height: 8),
              Text(
                descricao!,
                textAlign: TextAlign.center,
                style: context.textos.bodyMedium
                    ?.copyWith(color: context.cores.onSurfaceVariant),
              ),
            ],
            if (acao != null) ...[const SizedBox(height: 24), acao!],
          ],
        ),
      ),
    );
  }
}
