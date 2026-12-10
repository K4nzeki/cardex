import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class FrankfurterClient {
  static const String apiUrl = 'https://api.frankfurter.dev/v2/rates?base=USD';

  Future<Map<String, double>> fetchRates() async {
    try {
      final response = await http.get(Uri.parse(apiUrl)).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final ratesRaw = data['rates'] as Map<String, dynamic>? ?? {};
        final rates = <String, double>{'USD': 1.0};
        ratesRaw.forEach((k, v) {
          rates[k] = (v as num).toDouble();
        });

        // Cache rates and timestamp
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cached_rates', jsonEncode(rates));
        await prefs.setInt('rates_timestamp', DateTime.now().millisecondsSinceEpoch);
        return rates;
      }
    } catch (_) {}

    // Fallback to cache
    return await getCachedRates();
  }

  Future<Map<String, double>> getCachedRates() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('cached_rates');
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final rates = <String, double>{'USD': 1.0};
        data.forEach((k, v) {
          rates[k] = (v as num).toDouble();
        });
        return rates;
      }
    } catch (_) {}
    return {'USD': 1.0};
  }
}
