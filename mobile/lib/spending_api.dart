import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef SpendingNodeTotal = ({int direct, int total});
typedef SpendingCurrencyTotal = ({
  int total,
  Map<String, int> categories,
  Map<String, SpendingNodeTotal> nodes,
});

String spendingDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

class SpendingTotals {
  SpendingTotals.fromResponse(Object? response, SpendingRange range) {
    const invalid = FormatException('Invalid desktop spending summary');
    if (response is! Map ||
        response['start'] != spendingDate(range.start) ||
        response['end'] != spendingDate(range.end) ||
        response['time_zone'] != ledgerTimeZone ||
        response['currencies'] is! Map) {
      throw invalid;
    }
    final currencies = <String, SpendingCurrencyTotal>{};
    for (final entry in (response['currencies'] as Map).entries) {
      final currency = entry.key;
      final value = entry.value;
      if (currency is! String ||
          !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
          value is! Map ||
          value['total_minor'] is! int ||
          value['legacy_totals'] is! Map ||
          value['node_totals'] is! Map) {
        throw invalid;
      }
      final total = value['total_minor'] as int;
      final flat = <String, int>{};
      for (final row in (value['legacy_totals'] as Map).entries) {
        if (!categories.containsKey(row.key) ||
            row.value is! int ||
            (row.value as int) < 0) {
          throw invalid;
        }
        flat[row.key as String] = row.value as int;
      }
      if (total < 0 ||
          flat.values.fold(0, (sum, amount) => sum + amount) != total) {
        throw invalid;
      }
      final nodes = <String, SpendingNodeTotal>{};
      for (final row in (value['node_totals'] as Map).entries) {
        final id = row.key;
        final split = row.value;
        if (id is! String || !ledgerUuid.hasMatch(id) || split is! Map) {
          throw invalid;
        }
        final direct = split['direct_minor'];
        final rolled = split['total_minor'];
        if (direct is! int ||
            rolled is! int ||
            direct < 0 ||
            rolled < direct ||
            rolled > total) {
          throw invalid;
        }
        nodes[id] = (direct: direct, total: rolled);
      }
      currencies[currency] = (
        total: total,
        categories: Map.unmodifiable(flat),
        nodes: Map.unmodifiable(nodes),
      );
    }
    byCurrency = Map.unmodifiable(currencies);
  }

  late final Map<String, SpendingCurrencyTotal> byCurrency;
}

class SpendingRequestError implements Exception {
  const SpendingRequestError(this.status);
  final int status;
}

class SpendingApi {
  SpendingApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const SpendingRequestError(401);
    }
  }

  final Uri endpoint;
  final String token;

  Future<SpendingTotals> load(SpendingRange range) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    final uri = endpoint
        .resolve('/v2/spending-summary')
        .replace(
          queryParameters: {
            'start': spendingDate(range.start),
            'end': spendingDate(range.end),
          },
        );
    Future<SpendingTotals> read() async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      if (response.statusCode != 200) {
        throw SpendingRequestError(response.statusCode);
      }
      final data = <int>[];
      await for (final chunk in response) {
        if (data.length + chunk.length > 1024 * 1024) {
          throw const FormatException('Desktop spending summary is too large');
        }
        data.addAll(chunk);
      }
      return SpendingTotals.fromResponse(jsonDecode(utf8.decode(data)), range);
    }

    try {
      return await read().timeout(const Duration(seconds: 10));
    } finally {
      client.close(force: true);
    }
  }
}
