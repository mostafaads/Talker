import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef EvidenceAmount = ({String currency, int minor, int exponent});
typedef CardFee = ({EvidenceAmount amount, bool included});
typedef MatchReceipt = ({
  EvidenceAmount amount,
  String? merchant,
  DateTime? date,
});
typedef ReceiptMatch = ({
  String receipt,
  String debit,
  String reason,
  MatchReceipt? details,
});
typedef CrossCurrencyDetail = ({
  CardRateObservation? observation,
  String? revision,
  List<ReceiptMatch> candidates,
});

String _units(BigInt minor, int exponent) {
  final digits = minor.toString().padLeft(exponent + 1, '0');
  if (exponent == 0) return digits;
  final boundary = digits.length - exponent;
  return '${digits.substring(0, boundary)}.${digits.substring(boundary)}';
}

String formatEvidenceAmount(EvidenceAmount amount) =>
    '${amount.currency} ${_units(BigInt.from(amount.minor), amount.exponent)}';

class CardRateObservation {
  const CardRateObservation._({
    required this.receipt,
    required this.debit,
    required this.numerator,
    required this.denominator,
    required this.transactionDay,
    required this.postedDay,
    required this.fee,
  });

  factory CardRateObservation.fromResponse(Object? value) {
    const invalid = FormatException('Invalid card rate observation');
    if (value is! Map) throw invalid;
    final receipt = _readAmount(
      value['base_currency'],
      value['base_amount_minor'],
      value['base_minor_unit_exponent'],
    );
    final debit = _readAmount(
      value['quote_currency'],
      value['debit_amount_minor'],
      value['quote_minor_unit_exponent'],
    );
    final amountForRate = value['rate_quote_minor'];
    final ratio = value['quote_per_base'];
    if (receipt.currency == debit.currency ||
        amountForRate is! int ||
        amountForRate <= 0 ||
        ratio is! Map) {
      throw invalid;
    }
    final numerator = _positiveInteger(ratio['numerator']);
    final denominator = _positiveInteger(ratio['denominator']);
    final ten = BigInt.from(10);
    if (numerator.gcd(denominator) != BigInt.one ||
        numerator * BigInt.from(receipt.minor) * ten.pow(debit.exponent) !=
            denominator *
                BigInt.from(amountForRate) *
                ten.pow(receipt.exponent)) {
      throw invalid;
    }

    final feeData = value['fee'];
    final kind = value['rate_kind'];
    CardFee? fee;
    if (kind == 'effective_card_rate' &&
        feeData == null &&
        amountForRate == debit.minor) {
      fee = null;
    } else if (kind == 'observed_card_conversion' && feeData is Map) {
      final amount = _readAmount(
        feeData['currency'],
        feeData['minor'],
        debit.exponent,
      );
      final treatment = feeData['treatment'];
      if (amount.currency != debit.currency ||
          (treatment != 'included_in_debit' &&
              treatment != 'separate_posting')) {
        throw invalid;
      }
      final included = treatment == 'included_in_debit';
      if (amountForRate != debit.minor - (included ? amount.minor : 0)) {
        throw invalid;
      }
      fee = (amount: amount, included: included);
    } else {
      throw invalid;
    }

    final instant = value['occurred_at'];
    final occurred = instant is String ? DateTime.tryParse(instant) : null;
    final day = _date(value['cairo_day']);
    if (occurred == null || !occurred.isUtc || cairoDay(occurred) != day) {
      throw invalid;
    }
    return CardRateObservation._(
      receipt: receipt,
      debit: debit,
      numerator: numerator,
      denominator: denominator,
      transactionDay: day,
      postedDay: value['posted_on'] == null ? null : _date(value['posted_on']),
      fee: fee,
    );
  }

  final EvidenceAmount receipt;
  final EvidenceAmount debit;
  final BigInt numerator;
  final BigInt denominator;
  final DateTime transactionDay;
  final DateTime? postedDay;
  final CardFee? fee;

  String get rateLabel {
    const precision = 6;
    final scaled = numerator * BigInt.from(10).pow(precision);
    final remainder = scaled.remainder(denominator);
    final rounded =
        scaled ~/ denominator +
        (remainder * BigInt.two >= denominator ? BigInt.one : BigInt.zero);
    final unit = '${debit.currency} per ${receipt.currency}';
    if (rounded == BigInt.zero) return 'Less than 0.000001 $unit';
    final number = _units(
      rounded,
      precision,
    ).replaceFirst(RegExp(r'\.?0+$'), '');
    return '${remainder == BigInt.zero ? '' : '≈ '}$number $unit';
  }

  static EvidenceAmount _readAmount(
    Object? currency,
    Object? minor,
    Object? exponent,
  ) {
    if (currency is! String ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        minor is! int ||
        minor <= 0 ||
        exponent is! int ||
        exponent < 0 ||
        exponent > 9) {
      throw const FormatException('Invalid evidence amount');
    }
    return (currency: currency, minor: minor, exponent: exponent);
  }

  static BigInt _positiveInteger(Object? value) {
    if (value is! String || !RegExp(r'^[1-9][0-9]{0,39}$').hasMatch(value)) {
      throw const FormatException('Invalid observed ratio');
    }
    return BigInt.parse(value);
  }

  static DateTime _date(Object? value) {
    if (value is! String ||
        !RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(value)) {
      throw const FormatException('Invalid observation date');
    }
    final day = DateTime.tryParse('${value}T00:00:00Z');
    if (day == null || !day.toIso8601String().startsWith('${value}T')) {
      throw const FormatException('Invalid observation date');
    }
    return day;
  }
}

class CrossCurrencyReadError implements Exception {
  const CrossCurrencyReadError(this.status, [this.code]);
  final int status;
  final String? code;
}

class CrossCurrencyEvidenceApi {
  CrossCurrencyEvidenceApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const CrossCurrencyReadError(401);
    }
  }

  final Uri endpoint;
  final String token;

  Future<CardRateObservation?> read(String transaction) async =>
      (await _read(transaction))['observation'];

  Future<CrossCurrencyDetail> detail(String transaction) async {
    final payload = await _read(transaction);
    final observation = payload['observation'] as CardRateObservation?;
    final revision = payload['revision'];
    final status = payload['status'];
    final candidates = payload['candidates'];
    const invalid = FormatException('Invalid receipt match details');
    if (candidates is! List ||
        (revision != null &&
            (revision is! String || !ledgerUuid.hasMatch(revision))) ||
        (observation != null
            ? status != 'linked' || revision == null || candidates.isNotEmpty
            : revision != null ||
                  status != (candidates.isEmpty ? 'unmatched' : 'review'))) {
      throw invalid;
    }
    final parsed = <ReceiptMatch>[];
    final seen = <(String, String)>{};
    for (final candidate in candidates) {
      if (candidate is! Map) throw invalid;
      final receipt = candidate['receipt_evidence_id'];
      final debit = candidate['debit_evidence_id'];
      final reason = candidate['reason'];
      if (receipt is! String ||
          !ledgerUuid.hasMatch(receipt) ||
          debit is! String ||
          !ledgerUuid.hasMatch(debit) ||
          (reason != 'strong_reference' && reason != 'owner_review') ||
          !seen.add((receipt, debit))) {
        throw invalid;
      }
      MatchReceipt? details;
      if (candidate['receipt'] case final summary?) {
        if (summary is! Map) throw invalid;
        final merchant = summary['merchant'];
        final date = summary['invoice_date'];
        if (merchant != null &&
            (merchant is! String ||
                merchant.trim().isEmpty ||
                merchant.runes.length > 120)) {
          throw invalid;
        }
        details = (
          amount: CardRateObservation._readAmount(
            summary['currency'],
            summary['total_minor'],
            summary['minor_unit_exponent'],
          ),
          merchant: merchant as String?,
          date: date == null ? null : CardRateObservation._date(date),
        );
      }
      parsed.add((
        receipt: receipt,
        debit: debit,
        reason: reason as String,
        details: details,
      ));
    }
    return (
      observation: observation,
      revision: revision as String?,
      candidates: List<ReceiptMatch>.unmodifiable(parsed),
    );
  }

  Future<CardRateObservation> approve(String decision, String payload) async {
    if (!ledgerUuid.hasMatch(decision)) {
      throw const FormatException('Invalid decision ID');
    }
    final submitted = jsonDecode(payload) as Map;
    final reply = await _exchange(
      'PUT',
      '/v2/cross-currency-link-decisions/$decision',
      payload,
    );
    if (reply['decision_id'] != decision ||
        reply['revision'] != decision ||
        reply['transaction_id'] != submitted['transaction_id'] ||
        reply['receipt_evidence_id'] != submitted['receipt_evidence_id'] ||
        reply['debit_evidence_id'] != submitted['debit_evidence_id']) {
      throw const FormatException('Invalid receipt approval acknowledgement');
    }
    return CardRateObservation.fromResponse(reply['observation']);
  }

  Future<Map> _read(String transaction) async {
    if (!ledgerUuid.hasMatch(transaction)) {
      throw const FormatException('Invalid transaction ID');
    }
    final payload = await _exchange(
      'GET',
      '/v2/transactions/$transaction/cross-currency-evidence',
    );
    if (payload['transaction_id'] != transaction ||
        !payload.containsKey('observation')) {
      throw const FormatException('Invalid cross-currency evidence response');
    }
    final observation = payload['observation'];
    return {
      ...payload,
      'observation': observation == null
          ? null
          : CardRateObservation.fromResponse(observation),
    };
  }

  Future<Map> _exchange(String method, String route, [String? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<Map> exchange() async {
      final request = await client.openUrl(method, endpoint.resolve(route));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final encoded = utf8.encode(body);
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close();
      final data = <int>[];
      await for (final chunk in response) {
        if (data.length + chunk.length > 512 * 1024) {
          throw const FormatException(
            'Cross-currency evidence response too large',
          );
        }
        data.addAll(chunk);
      }
      final status = response.statusCode;
      if (status != 200 && !(method == 'PUT' && status == 201)) {
        String? code;
        try {
          final error = jsonDecode(utf8.decode(data));
          if (error is Map && error['error'] is String) {
            code = error['error'] as String;
          }
        } on FormatException {
          // An older desktop can return an empty or non-JSON 404.
        }
        throw CrossCurrencyReadError(status, code);
      }
      final payload = jsonDecode(utf8.decode(data));
      if (payload is! Map) {
        throw const FormatException('Invalid receipt response');
      }
      return payload;
    }

    try {
      return await exchange().timeout(const Duration(seconds: 10));
    } finally {
      client.close(force: true);
    }
  }
}
