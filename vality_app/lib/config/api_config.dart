import 'package:shared_preferences/shared_preferences.dart';

/// Endereço do backend, token de acesso e nome de quem está operando —
/// tudo configurável pelo próprio app.
///
/// Antes o endereço era fixo no código, então toda vez que o IP do PC
/// mudava era preciso gerar um APK novo. Agora fica salvo no celular e
/// pode ser trocado na tela de Configurações.
class ApiConfig {
  static const String _chaveUrl = 'base_url';
  static const String _chaveToken = 'api_token';
  static const String _chaveOperador = 'operador';

  /// Usado só na primeira abertura, antes de o usuário configurar.
  static const String padrao = 'http://192.168.10.100:8000';

  static String _baseUrl = padrao;
  static String _token = '';
  static String _operador = '';

  /// Endereço em uso. Leia sempre por aqui.
  static String get baseUrl => _baseUrl;

  /// Token exigido pelo backend no header `X-API-Token`.
  ///
  /// O servidor fica aberto na rede da loja (`--host 0.0.0.0`) pra o
  /// celular alcançar o PC. Sem token, qualquer aparelho no mesmo Wi-Fi
  /// conseguia apagar o cadastro inteiro.
  static String get token => _token;

  /// Quem está usando o app. Vai junto em toda baixa, pro histórico
  /// dizer **quem** fez — são duas pessoas no mesmo balcão, e um log de
  /// auditoria sem autor não audita nada.
  static String get operador => _operador;

  static bool get configurado => _token.isNotEmpty;

  /// Chame uma vez no início do app (antes do runApp).
  static Future<void> carregar() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrl = prefs.getString(_chaveUrl) ?? padrao;
    _token = prefs.getString(_chaveToken) ?? '';
    _operador = prefs.getString(_chaveOperador) ?? '';
  }

  /// Salva e passa a usar na hora.
  static Future<void> salvar({
    String? url,
    String? token,
    String? operador,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    if (url != null) {
      _baseUrl = normalizar(url);
      await prefs.setString(_chaveUrl, _baseUrl);
    }
    if (token != null) {
      _token = token.trim();
      await prefs.setString(_chaveToken, _token);
    }
    if (operador != null) {
      _operador = operador.trim();
      await prefs.setString(_chaveOperador, _operador);
    }
  }

  /// Conserta os erros comuns de digitação: falta de http:// e de porta.
  /// Foi exatamente isso que deu o erro "No host specified in URI".
  static String normalizar(String entrada) {
    var url = entrada.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isEmpty) return padrao;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    // se não tem porta depois do host, assume 8000
    final semEsquema = url.replaceFirst(RegExp(r'^https?://'), '');
    if (!semEsquema.contains(':')) {
      url = '$url:8000';
    }
    return url;
  }

  // Endpoints
  static const String produtos = '/produtos';
  static const String lotes = '/lotes';
  static const String alertasVencendo = '/alertas/vencendo';
  static const String alertasRuptura = '/alertas/ruptura';
  static const String painel = '/relatorios/painel';
  static const String perdas = '/relatorios/perdas';
  static const String notas = '/nfe';
}
