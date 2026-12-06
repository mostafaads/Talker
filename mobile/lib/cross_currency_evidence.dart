import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef EvidenceAmount = ({String currency, int minor, int exponent});
typedef CardFee = ({EvidenceAmount amount, bool included});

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
  const CrossCurrencyReadError(this.status);
  final int status;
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

  Future<CardRateObservation?> read(String transaction) async {
    if (!ledgerUuid.hasMatch(transaction)) {
      throw const FormatException('Invalid transaction ID');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<CardRateObservation?> exchange() async {
      final request = await client.getUrl(
        endpoint.resolve(
          '/v2/transactions/$transaction/cross-currency-evidence',
        ),
      );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      if (response.statusCode != 200) {
        throw CrossCurrencyReadError(response.statusCode);
      }
      final data = <int>[];
      await for (final chunk in response) {
        if (data.length + chunk.length > 512 * 1024) {
          throw const FormatException(
            'Cross-currency evidence response too large',
          );
        }
        data.addAll(chunk);
      }
      final payload = jsonDecode(utf8.decode(data));
      if (payload is! Map ||
          payload['transaction_id'] != transaction ||
          !payload.containsKey('observation')) {
        throw const FormatException('Invalid cross-currency evidence response');
      }
      final observation = payload['observation'];
      return observation == null
          ? null
          : CardRateObservation.fromResponse(observation);
    }

    try {
      return await exchange().timeout(const Duration(seconds: 10));
    } finally {
      client.close(force: true);
    }
  }
}
