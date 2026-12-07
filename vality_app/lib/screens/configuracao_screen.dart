import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../services/api_service.dart';
import '../services/notificacao_service.dart';
import '../theme/cores_estado.dart';

/// Endereço do servidor, token de acesso e quem está operando.
///
/// O "Testar conexão" verifica as duas coisas em sequência e diz **qual**
/// das duas falhou. Antes um erro de token e um servidor desligado
/// apareciam com a mesma mensagem, e quem estava instalando não tinha
/// como saber onde mexer.
class ConfiguracaoScreen extends StatefulWidget {
  const ConfiguracaoScreen({super.key});

  @override
  State<ConfiguracaoScreen> createState() => _ConfiguracaoScreenState();
}

class _ConfiguracaoScreenState extends State<ConfiguracaoScreen> {
  final _api = ApiService();

  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _operadorCtrl;

  bool _testando = false;
  bool _mostrarToken = false;
  String? _resultado;
  bool _sucesso = false;
  int? _avisosAgendados;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: ApiConfig.baseUrl);
    _tokenCtrl = TextEditingController(text: ApiConfig.token);
    _operadorCtrl = TextEditingController(text: ApiConfig.operador);
    _contarAvisos();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _operadorCtrl.dispose();
    super.dispose();
  }

  Future<void> _contarAvisos() async {
    final quantos = await NotificacaoService.avisosAgendados();
    if (mounted) setState(() => _avisosAgendados = quantos);
  }

  Future<void> _testar() async {
    setState(() {
      _testando = true;
      _resultado = null;
    });

    final url = ApiConfig.normalizar(_urlCtrl.text);
    final token = _tokenCtrl.text.trim();

    // Passo 1: o servidor está de pé? (rota aberta, sem token)
    final respondeu = await _api.testarConexao(urlAlternativa: url);
    if (!respondeu) {
      if (!mounted) return;
      setState(() {
        _sucesso = false;
        _testando = false;
        _resultado = 'Não achei o servidor em $url.\n\n'
            'Confira se o backend está rodando no PC e se o celular está '
            'no mesmo Wi-Fi. Pra descobrir o IP, rode "ipconfig" no PC.';
      });
      return;
    }

    // Passo 2: o token é aceito?
    try {
      await _api.testarToken(urlAlternativa: url, token: token);
      if (!mounted) return;
      setState(() {
        _sucesso = true;
        _resultado = 'Tudo certo! Servidor respondeu e o token foi aceito.';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sucesso = false;
        _resultado = 'O servidor respondeu, mas recusou o token.\n\n'
            '${e.mensagem}\n\n'
            'O token aparece no log do servidor quando ele inicia, e fica '
            'salvo no arquivo ".vality_token" na pasta do backend.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sucesso = false;
        _resultado = '$e';
      });
    } finally {
      if (mounted) setState(() => _testando = false);
    }
  }

  Future<void> _salvar() async {
    await ApiConfig.salvar(
      url: _urlCtrl.text,
      token: _tokenCtrl.text,
      operador: _operadorCtrl.text,
    );
    // Endereço novo = dados novos: vale reagendar os avisos.
    ReagendarAoMudar.dispare();
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _titulo(context, 'Endereço do servidor'),
            Text(
              'É o IP do computador onde o sistema está rodando. '
              'Para descobrir, rode "ipconfig" nesse PC e veja o '
              'Endereço IPv4.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Servidor',
                border: OutlineInputBorder(),
                hintText: '192.168.0.15:8000',
                helperText: 'Se faltar http:// ou a porta, o app completa.',
              ),
            ),
            const SizedBox(height: 28),
            _titulo(context, 'Token de acesso'),
            Text(
              'O servidor fica aberto no Wi-Fi da loja pra o celular '
              'alcançar o PC. O token impede que qualquer outro aparelho '
              'na mesma rede mexa no estoque.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tokenCtrl,
              obscureText: !_mostrarToken,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Token',
                border: const OutlineInputBorder(),
                helperText:
                    'Está no arquivo ".vality_token", na pasta do backend.',
                helperMaxLines: 2,
                suffixIcon: IconButton(
                  icon: Icon(
                    _mostrarToken ? Icons.visibility_off : Icons.visibility,
                  ),
                  tooltip: _mostrarToken ? 'Esconder' : 'Mostrar',
                  onPressed: () =>
                      setState(() => _mostrarToken = !_mostrarToken),
                ),
              ),
            ),
            const SizedBox(height: 28),
            _titulo(context, 'Quem está usando'),
            Text(
              'Vai junto em toda baixa, pro histórico dizer quem fez.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _operadorCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nome',
                border: OutlineInputBorder(),
                hintText: 'Ex: Maria',
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _testando ? null : _testar,
                    icon: _testando
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_find),
                    label: Text(_testando ? 'Testando...' : 'Testar conexão'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _salvar,
                    icon: const Icon(Icons.save),
                    label: const Text('Salvar'),
                  ),
                ),
              ],
            ),
            if (_resultado != null) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _sucesso
                      ? context.estados.positivo.fundo
                      : context.estados.vencido.fundo,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _sucesso
                        ? context.estados.positivo.borda
                        : context.estados.vencido.borda,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _sucesso ? Icons.check_circle : Icons.error_outline,
                      color: _sucesso
                          ? context.estados.positivo.conteudo
                          : context.estados.vencido.conteudo,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_resultado!)),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 32),
            const Divider(),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Avisos agendados'),
              subtitle: Text(
                _avisosAgendados == null
                    ? 'Verificando...'
                    : '$_avisosAgendados aviso(s) na fila do Android, '
                        'às ${NotificacaoService.horaAlerta}h',
              ),
              trailing: IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Reagendar agora',
                onPressed: () async {
                  // O messenger é capturado antes do await: depois dele
                  // este `context` pode já não valer.
                  final messenger = ScaffoldMessenger.of(context);
                  await NotificacaoService.reagendar();
                  await _contarAvisos();
                  if (!mounted) return;
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Avisos recalculados.')),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Os avisos ficam agendados no próprio Android, com o texto '
              'já pronto. Por isso funcionam mesmo com o app fechado e '
              'sem depender de internet na hora.',
              style: context.textos.bodySmall
                  ?.copyWith(color: context.cores.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _titulo(BuildContext context, String texto) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(texto, style: Theme.of(context).textTheme.titleMedium),
      );
}
