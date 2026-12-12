import 'dart:convert';
import 'package:http/http.dart' as http;

class TCGdexClient {
  Future<List<dynamic>> searchCards(String name, {String? localId}) async {
    final uri = Uri.https('api.tcgdex.net', '/v2/en/cards', {
      'name': name,
      if (localId != null) 'localId': localId,
    });
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await http.get(uri).timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) {
          return jsonDecode(response.body) as List<dynamic>;
        }
      } catch (_) {}
    }
    return [];
  }

  Future<Map<String, dynamic>?> getCardDetail(String cardId) async {
    try {
      final uri = Uri.https('api.tcgdex.net', '/v2/en/cards/$cardId');
      final response = await http.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }
}
