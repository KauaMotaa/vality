import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/lote.dart';
import '../models/nota_entrada.dart';
import '../models/produto.dart';
import '../utils/formato.dart';

/// Erro vindo da API, já com a mensagem que o backend escreveu.
///
/// Antes toda falha virava `Exception('Erro ao listar produtos (500)')`
/// e a tela mostrava isso pra uma funcionária do mercado. O backend
/// manda mensagens boas em `detail` ("Lote tem 5 e a baixa pedida é de
/// 6") — o que faltava era alguém ler.
class ApiException implements Exception {
  final int status;
  final String mensagem;

  const ApiException(this.status, this.mensagem);

  bool get semAutorizacao => status == 401 || status == 403;
  bool get conflito => status == 409;

  @override
  String toString() => mensagem;
}

/// Servidor fora do ar, IP errado, Wi-Fi caiu.
class SemConexaoException implements Exception {
  final String mensagem;
  const SemConexaoException([
    this.mensagem = 'Não conectei no servidor. Confira se o PC está ligado '
        'e se o celular está no mesmo Wi-Fi.',
  ]);

  @override
  String toString() => mensagem;
}

/// Toda conversa com o backend passa por aqui. A UI nunca chama http
/// direto — ela chama o ApiService. Isso mantém as telas limpas e, se um
/// dia a API mudar, você conserta num lugar só.
class ApiService {
  static const Duration _timeout = Duration(seconds: 12);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (ApiConfig.token.isNotEmpty) 'X-API-Token': ApiConfig.token,
      };

  Uri _uri(String caminho, [Map<String, String>? query]) =>
      Uri.parse('${ApiConfig.baseUrl}$caminho').replace(
        queryParameters: query?.isEmpty == true ? null : query,
      );

  /// Centraliza o tratamento de erro: timeout, socket e status HTTP.
  Future<dynamic> _enviar(
    Future<http.Response> Function() requisicao, {
    List<int> ok = const [200, 201, 204],
  }) async {
    http.Response resposta;
    try {
      resposta = await requisicao().timeout(_timeout);
    } on SocketException {
      throw const SemConexaoException();
    } on HttpException {
      throw const SemConexaoException();
    } on FormatException {
      throw const ApiException(0, 'Endereço do servidor inválido.');
    } catch (_) {
      throw const SemConexaoException();
    }

    if (!ok.contains(resposta.statusCode)) {
      throw ApiException(resposta.statusCode, _mensagemDeErro(resposta));
    }

    if (resposta.statusCode == 204 || resposta.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(resposta.bodyBytes));
  }

  /// Extrai `detail` do corpo. O FastAPI manda string em erro de regra
  /// de negócio e uma lista de objetos em erro de validação (422).
  String _mensagemDeErro(http.Response resposta) {
    if (resposta.statusCode == 401) {
      return 'O servidor pediu o token de acesso. Preencha o token em '
          'Configurações.';
    }
    if (resposta.statusCode == 403) {
      return 'Token de acesso inválido. Confira o valor em Configurações.';
    }

    try {
      final corpo = jsonDecode(utf8.decode(resposta.bodyBytes));
      final detalhe = corpo is Map ? corpo['detail'] : null;

      if (detalhe is String) return detalhe;
      if (detalhe is List && detalhe.isNotEmpty) {
        final primeiro = detalhe.first;
        if (primeiro is Map && primeiro['msg'] != null) {
          final campo = (primeiro['loc'] as List?)?.last;
          final msg = primeiro['msg'];
          return campo != null ? '$campo: $msg' : '$msg';
        }
      }
    } catch (_) {
      // corpo não era JSON — cai na mensagem genérica
    }
    return 'O servidor respondeu ${resposta.statusCode}.';
  }

  List<T> _lista<T>(dynamic dados, T Function(Map<String, dynamic>) de) =>
      (dados as List<dynamic>)
          .map((e) => de(e as Map<String, dynamic>))
          .toList();

  // ===================================================== conexão ====

  /// Healthcheck. É rota aberta de propósito, então distingue "servidor
  /// fora do ar" de "token errado" — se exigisse token, as duas falhas
  /// apareceriam iguais pra quem está instalando.
  Future<bool> testarConexao({String? urlAlternativa}) async {
    final base = urlAlternativa != null
        ? ApiConfig.normalizar(urlAlternativa)
        : ApiConfig.baseUrl;
    try {
      final resposta = await http.get(Uri.parse('$base/')).timeout(_timeout);
      if (resposta.statusCode != 200) return false;
      final corpo = jsonDecode(utf8.decode(resposta.bodyBytes));
      return corpo is Map && corpo['servico'] == 'vality';
    } catch (_) {
      return false;
    }
  }

  /// Confere se o token configurado é aceito.
  Future<void> testarToken({String? urlAlternativa, String? token}) async {
    final base = urlAlternativa != null
        ? ApiConfig.normalizar(urlAlternativa)
        : ApiConfig.baseUrl;
    final chave = token ?? ApiConfig.token;
    await _enviar(
      () => http.get(
        Uri.parse('$base${ApiConfig.produtos}'),
        headers: {
          'Content-Type': 'application/json',
          if (chave.isNotEmpty) 'X-API-Token': chave,
        },
      ),
      ok: const [200],
    );
  }

  // ==================================================== produtos ====

  Future<List<Produto>> listarProdutos({String? busca}) async {
    final dados = await _enviar(
      () => http.get(
        _uri(ApiConfig.produtos,
            {if (busca != null && busca.isNotEmpty) 'busca': busca}),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, Produto.fromJson);
  }

  Future<Produto> criarProduto({
    required String nome,
    String? codigoBarras,
    String? categoria,
    String unidadeMedida = 'un',
    double estoqueMinimo = 0,
  }) async {
    final dados = await _enviar(
      () => http.post(
        _uri(ApiConfig.produtos),
        headers: _headers,
        body: jsonEncode({
          'nome': nome,
          'codigo_barras': codigoBarras,
          'categoria': categoria,
          'unidade_medida': unidadeMedida,
          'estoque_minimo': estoqueMinimo.toStringAsFixed(3),
        }),
      ),
      ok: const [201],
    );
    return Produto.fromJson(dados as Map<String, dynamic>);
  }

  /// Corrige o cadastro sem destruir nada. Não existia: nome errado só
  /// se resolvia excluindo o produto, o que levava o histórico junto.
  Future<Produto> atualizarProduto(
    int produtoId, {
    String? nome,
    String? codigoBarras,
    String? categoria,
    String? unidadeMedida,
    double? estoqueMinimo,
  }) async {
    final corpo = <String, dynamic>{
      if (nome != null) 'nome': nome,
      if (codigoBarras != null) 'codigo_barras': codigoBarras,
      if (categoria != null) 'categoria': categoria,
      if (unidadeMedida != null) 'unidade_medida': unidadeMedida,
      if (estoqueMinimo != null)
        'estoque_minimo': estoqueMinimo.toStringAsFixed(3),
    };
    final dados = await _enviar(
      () => http.patch(
        _uri('${ApiConfig.produtos}/$produtoId'),
        headers: _headers,
        body: jsonEncode(corpo),
      ),
      ok: const [200],
    );
    return Produto.fromJson(dados as Map<String, dynamic>);
  }

  /// Exclusão lógica. Sem `forcar`, o backend recusa com 409 se ainda
  /// houver estoque — a tela usa isso pra avisar antes de insistir.
  /// Devolve a quantidade em estoque quando é recusado, ou `null` se
  /// excluiu.
  Future<double?> excluirProduto(int produtoId, {bool forcar = false}) async {
    try {
      await _enviar(
        () => http.delete(
          _uri(
            '${ApiConfig.produtos}/$produtoId',
            {if (forcar) 'forcar': 'true'},
          ),
          headers: _headers,
        ),
        ok: const [200, 204],
      );
      return null;
    } on ApiException catch (e) {
      if (e.conflito) {
        // o backend informa quantas unidades ainda tem na mensagem
        final numero = RegExp(r'([\d.,]+)').firstMatch(e.mensagem);
        final bruto = numero?.group(1)?.replaceAll(',', '.');
        return bruto != null ? (double.tryParse(bruto) ?? 0) : 0;
      }
      rethrow;
    }
  }

  // ======================================================= lotes ====

  Future<List<Lote>> listarLotes({bool apenasComSaldo = true}) async {
    final dados = await _enviar(
      () => http.get(
        _uri(ApiConfig.lotes, {'apenas_com_saldo': '$apenasComSaldo'}),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, Lote.fromJson);
  }

  Future<List<Lote>> lotesVencendo({int? dias}) async {
    final dados = await _enviar(
      () => http.get(
        _uri(ApiConfig.alertasVencendo, {if (dias != null) 'dias': '$dias'}),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, Lote.fromJson);
  }

  /// Todos os lotes de um produto, INCLUSIVE os já zerados — é o que a
  /// tela de detalhe usa pra deixar apagar lote antigo.
  Future<List<Lote>> lotesDoProduto(int produtoId) async {
    final dados = await _enviar(
      () => http.get(
        _uri('${ApiConfig.produtos}/$produtoId/lotes'),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, Lote.fromJson);
  }

  /// Registra uma entrada de mercadoria (novo lote).
  Future<void> criarLote({
    required int produtoId,
    required double quantidade,
    required DateTime dataValidade,
    String? fornecedor,
    double? precoCusto,
    double? precoVenda,
  }) async {
    await _enviar(
      () => http.post(
        _uri('${ApiConfig.produtos}/$produtoId/lotes'),
        headers: _headers,
        body: jsonEncode({
          'quantidade_atual': quantidade.toStringAsFixed(3),
          'data_validade': dataIso(dataValidade),
          'fornecedor': fornecedor,
          'preco_custo': precoCusto?.toStringAsFixed(2),
          'preco_venda': precoVenda?.toStringAsFixed(2),
        }),
      ),
      ok: const [201],
    );
  }

  /// Corrige validade, custo, preço de venda ou fornecedor do lote.
  ///
  /// A operação mais comum do dia a dia — digitar 2027 em vez de 2026 —
  /// e a que não existia.
  Future<void> atualizarLote(
    int loteId, {
    DateTime? dataValidade,
    String? fornecedor,
    double? precoCusto,
    double? precoVenda,
  }) async {
    await _enviar(
      () => http.patch(
        _uri('${ApiConfig.lotes}/$loteId'),
        headers: _headers,
        body: jsonEncode({
          if (dataValidade != null) 'data_validade': dataIso(dataValidade),
          if (fornecedor != null) 'fornecedor': fornecedor,
          if (precoCusto != null) 'preco_custo': precoCusto.toStringAsFixed(2),
          if (precoVenda != null) 'preco_venda': precoVenda.toStringAsFixed(2),
        }),
      ),
      ok: const [200],
    );
  }

  /// Dá baixa no lote, **total ou parcial**.
  ///
  /// `tipo`: 'saida_perda' (produto perdido) ou 'saida_venda'.
  /// A baixa parcial era o furo nº 1: as telas mandavam sempre o saldo
  /// inteiro, então "vendi 3 dos 12" não tinha como ser registrado.
  Future<void> registrarSaida({
    required int loteId,
    required double quantidade,
    required String tipo,
    String? observacao,
  }) async {
    await _enviar(
      () => http.post(
        _uri('${ApiConfig.lotes}/$loteId/saida'),
        headers: _headers,
        body: jsonEncode({
          'quantidade': quantidade.toStringAsFixed(3),
          'origem': 'manual',
          'tipo': tipo,
          'observacao': observacao,
          'autor': ApiConfig.operador.isEmpty ? null : ApiConfig.operador,
        }),
      ),
      ok: const [200],
    );
  }

  /// Baixa por produto em FEFO — sai primeiro o que vence antes.
  Future<int> registrarSaidaFefo({
    required int produtoId,
    required double quantidade,
    required String tipo,
  }) async {
    final dados = await _enviar(
      () => http.post(
        _uri('${ApiConfig.produtos}/$produtoId/saida'),
        headers: _headers,
        body: jsonEncode({
          'quantidade': quantidade.toStringAsFixed(3),
          'origem': 'manual',
          'tipo': tipo,
          'autor': ApiConfig.operador.isEmpty ? null : ApiConfig.operador,
        }),
      ),
      ok: const [200],
    );
    return (dados as List<dynamic>).length;
  }

  /// Contagem de inventário: "contei e tem 7".
  Future<bool> ajustarLote({
    required int loteId,
    required double quantidadeContada,
    String? observacao,
  }) async {
    final dados = await _enviar(
      () => http.post(
        _uri('${ApiConfig.lotes}/$loteId/ajuste'),
        headers: _headers,
        body: jsonEncode({
          'quantidade_contada': quantidadeContada.toStringAsFixed(3),
          'observacao': observacao,
          'autor': ApiConfig.operador.isEmpty ? null : ApiConfig.operador,
        }),
      ),
      ok: const [200],
    );
    // `null` significa que a contagem conferia com o sistema
    return dados != null;
  }

  Future<List<Movimentacao>> movimentacoesDoLote(int loteId) async {
    final dados = await _enviar(
      () => http.get(
        _uri('${ApiConfig.lotes}/$loteId/movimentacoes'),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, Movimentacao.fromJson);
  }

  /// Exclusão lógica — use só pra corrigir cadastro errado.
  Future<void> excluirLote(int loteId) async {
    await _enviar(
      () => http.delete(_uri('${ApiConfig.lotes}/$loteId'), headers: _headers),
      ok: const [200, 204],
    );
  }

  // ================================================== relatórios ====

  Future<ResumoPainel> painel() async {
    final dados = await _enviar(
      () => http.get(_uri(ApiConfig.painel), headers: _headers),
      ok: const [200],
    );
    return ResumoPainel.fromJson(dados as Map<String, dynamic>);
  }

  Future<List<PerdaMensal>> perdasMensais({int meses = 12}) async {
    final dados = await _enviar(
      () => http.get(
        _uri(ApiConfig.perdas, {'meses': '$meses'}),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, PerdaMensal.fromJson);
  }

  Future<List<ProdutoEmRuptura>> produtosEmRuptura() async {
    final dados = await _enviar(
      () => http.get(_uri(ApiConfig.alertasRuptura), headers: _headers),
      ok: const [200],
    );
    return _lista(dados, ProdutoEmRuptura.fromJson);
  }

  // ======================================================== NF-e ====

  Future<List<NotaEntrada>> listarNotas({bool apenasPendentes = true}) async {
    final dados = await _enviar(
      () => http.get(
        _uri(ApiConfig.notas, {'apenas_pendentes': '$apenasPendentes'}),
        headers: _headers,
      ),
      ok: const [200],
    );
    return _lista(dados, NotaEntrada.fromJson);
  }

  Future<NotaEntrada> obterNota(int notaId) async {
    final dados = await _enviar(
      () => http.get(_uri('${ApiConfig.notas}/$notaId'), headers: _headers),
      ok: const [200],
    );
    return NotaEntrada.fromJson(dados as Map<String, dynamic>);
  }

  /// Envia o XML da nota. Monta o rascunho sem tocar no estoque.
  Future<NotaEntrada> importarNota({
    required List<int> conteudo,
    required String nomeArquivo,
  }) async {
    final pedido = http.MultipartRequest(
      'POST',
      _uri('${ApiConfig.notas}/importar'),
    );
    if (ApiConfig.token.isNotEmpty) {
      pedido.headers['X-API-Token'] = ApiConfig.token;
    }
    pedido.files.add(
      http.MultipartFile.fromBytes('arquivo', conteudo, filename: nomeArquivo),
    );

    final dados = await _enviar(
      () async => http.Response.fromStream(await pedido.send()),
      ok: const [201],
    );
    return NotaEntrada.fromJson(dados as Map<String, dynamic>);
  }

  /// Conferência item por item: validade, preço de venda, ignorar.
  Future<void> atualizarItemNota({
    required int notaId,
    required int itemId,
    DateTime? dataValidade,
    double? precoVenda,
    bool? ignorado,
    int? produtoId,
  }) async {
    await _enviar(
      () => http.patch(
        _uri('${ApiConfig.notas}/$notaId/itens/$itemId'),
        headers: _headers,
        body: jsonEncode({
          if (dataValidade != null) 'data_validade': dataIso(dataValidade),
          if (precoVenda != null) 'preco_venda': precoVenda.toStringAsFixed(2),
          if (ignorado != null) 'ignorado': ignorado,
          if (produtoId != null) 'produto_id': produtoId,
        }),
      ),
      ok: const [200],
    );
  }

  Future<ResultadoConfirmacao> confirmarNota(int notaId) async {
    final dados = await _enviar(
      () => http.post(
        _uri(
          '${ApiConfig.notas}/$notaId/confirmar',
          {if (ApiConfig.operador.isNotEmpty) 'autor': ApiConfig.operador},
        ),
        headers: _headers,
      ),
      ok: const [200],
    );
    return ResultadoConfirmacao.fromJson(dados as Map<String, dynamic>);
  }

  Future<void> descartarNota(int notaId) async {
    await _enviar(
      () => http.delete(_uri('${ApiConfig.notas}/$notaId'), headers: _headers),
      ok: const [200, 204],
    );
  }
}
