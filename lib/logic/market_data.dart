import 'dart:convert';

import 'package:http/http.dart' as http;

/// Free, key-less price sources used from the phone (no server).
class MarketData {
  MarketData({http.Client? client}) : _client = client;

  // A named parameter can't be private, hence the initializer above.
  // ignore_for_file: prefer_initializing_formals
  final http.Client? _client;

  Future<Map<String, dynamic>> _get(Uri url) async {
    final c = _client ?? http.Client();
    try {
      final res = await c.get(url).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        throw Exception('${url.host} returned ${res.statusCode}');
      }
      return jsonDecode(res.body) as Map<String, dynamic>;
    } finally {
      if (_client == null) c.close();
    }
  }

  /// Rupees per one unit of [currency] (ECB reference rates via Frankfurter).
  Future<double> inrPer(String currency) async {
    final j = await _get(
      Uri.https('api.frankfurter.app', '/latest', {
        'from': currency,
        'to': 'INR',
      }),
    );
    return ((j['rates'] as Map)['INR'] as num).toDouble();
  }

  /// Prices in rupees of CoinGecko coin ids ("bitcoin", "ethereum").
  Future<Map<String, double>> cryptoInr(Iterable<String> ids) async {
    final list = ids
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (list.isEmpty) return const {};
    final j = await _get(
      Uri.https('api.coingecko.com', '/api/v3/simple/price', {
        'ids': list.join(','),
        'vs_currencies': 'inr',
      }),
    );
    return {
      for (final e in j.entries)
        if (e.value is Map && (e.value as Map)['inr'] is num)
          e.key: ((e.value as Map)['inr'] as num).toDouble(),
    };
  }
}
