import 'dart:convert';
import 'package:http/http.dart' as http;

class TCGdexClient {
  static const String baseUrl = 'https://api.tcgdex.net/v2/en';

  Future<List<dynamic>> searchCards(String name) async {
    try {
      final response = await http.get(Uri.parse('$baseUrl/cards?name=$name')).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
    } catch (_) {
      // Retry once on failure
      try {
        final response = await http.get(Uri.parse('$baseUrl/cards?name=$name')).timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) {
          return jsonDecode(response.body) as List<dynamic>;
        }
      } catch (_) {}
    }
    return [];
  }

  Future<Map<String, dynamic>?> getCardDetail(String cardId) async {
    try {
      final response = await http.get(Uri.parse('$baseUrl/cards/$cardId')).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }
}
