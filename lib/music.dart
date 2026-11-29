import 'dart:convert';

import 'package:http/http.dart' as http;

/// Anahtar koda yazılmaz, çalıştırırken verilir:
/// flutter run --dart-define=YT_API_KEY=anahtarin
const _ytKey = String.fromEnvironment('YT_API_KEY');

class Music {
  static bool get hasKey => _ytKey.isNotEmpty;

  /// Şarkı adından ilk uygun videoyu bulur (çocuk odası için sıkı güvenli arama).
  static Future<({String id, String title})?> search(String query) async {
    if (!hasKey || query.trim().isEmpty) return null;
    final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', {
      'part': 'snippet',
      'type': 'video',
      'maxResults': '1',
      'videoCategoryId': '10', // Müzik
      'safeSearch': 'strict',
      'q': query,
      'key': _ytKey,
    });
    final r = await http.get(uri);
    if (r.statusCode != 200) return null;
    final items = jsonDecode(r.body)['items'] as List;
    if (items.isEmpty) return null;
    final it = items.first;
    return (
      id: it['id']['videoId'] as String,
      title: it['snippet']['title'] as String,
    );
  }
}
