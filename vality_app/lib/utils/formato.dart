/// Formatação de dinheiro e quantidade, num lugar só.
///
/// Antes cada tela tinha a sua: o painel formatava moeda com um
/// `replaceAllMapped` próprio, e as outras telas interpolavam o número
/// cru. O resultado era "R$ 1234.5" numa tela e "R$ 1.234,50" na outra.
library;

/// Converte o que vem do JSON em número.
///
/// O backend serializa decimal como **string** (`"1.500"`), que é o
/// certo pra não perder precisão no caminho. Mas aceitamos número
/// também: se um dia a serialização mudar, o app não quebra.
double? paraDouble(dynamic valor) {
  if (valor == null) return null;
  if (valor is num) return valor.toDouble();
  if (valor is String) return double.tryParse(valor);
  return null;
}

double paraDoubleOuZero(dynamic valor) => paraDouble(valor) ?? 0;

/// R$ 1.234,56
String moeda(double? valor) {
  if (valor == null) return '—';
  final negativo = valor < 0;
  final partes = valor.abs().toStringAsFixed(2).split('.');
  final centavos = partes[1];
  var inteiro = partes[0];

  inteiro = inteiro.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]}.',
  );
  return '${negativo ? '-' : ''}R\$ $inteiro,$centavos';
}

/// 3 vira "3"; 1.5 vira "1,5"; 0.75 vira "0,75".
///
/// Sem zeros pendurados: "1,500 kg" lido às pressas no balcão parece
/// mil e quinhentos.
String quantidade(double valor) {
  var texto = valor.toStringAsFixed(3);
  if (texto.contains('.')) {
    texto = texto.replaceAll(RegExp(r'0+$'), '');
    texto = texto.replaceAll(RegExp(r'\.$'), '');
  }
  return texto.replaceAll('.', ',');
}

/// "1,5 kg" — quantidade com a unidade do produto.
String quantidadeComUnidade(double valor, String unidade) =>
    '${quantidade(valor)} $unidade';

/// dd/mm/aaaa
String dataBr(DateTime data) =>
    '${_doisDigitos(data.day)}/${_doisDigitos(data.month)}/${data.year}';

/// aaaa-mm-dd — o formato que o backend espera.
String dataIso(DateTime data) => '${data.year.toString().padLeft(4, '0')}-'
    '${_doisDigitos(data.month)}-${_doisDigitos(data.day)}';

/// "janeiro de 2026"
String mesAno(int ano, int mes) => '${_meses[mes - 1]} de $ano';

String _doisDigitos(int n) => n.toString().padLeft(2, '0');

const List<String> _meses = [
  'janeiro',
  'fevereiro',
  'março',
  'abril',
  'maio',
  'junho',
  'julho',
  'agosto',
  'setembro',
  'outubro',
  'novembro',
  'dezembro',
];

/// Texto de urgência a partir dos dias que faltam.
///
/// Recebe os dias em vez de calcular a partir de "hoje" porque o texto
/// das notificações é escrito na perspectiva da data em que o aviso vai
/// tocar, não da data em que foi agendado.
String situacaoValidade(int dias) {
  if (dias < 0) return 'Venceu há ${-dias} dia(s)';
  if (dias == 0) return 'Vence hoje';
  if (dias == 1) return 'Vence amanhã';
  return 'Vence em $dias dias';
}
