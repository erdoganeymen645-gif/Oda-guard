import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'keys.dart';

/// Anahtar koda yazılmaz, derlemede GitHub secret'tan gelir:
/// --dart-define=GEMINI_KEY=...
const _envKey = String.fromEnvironment('GEMINI_KEY');

/// GitHub secret doluysa o, değilse keys.dart içindeki anahtar kullanılır.
String get _geminiKey => _envKey.isNotEmpty ? _envKey : kGeminiKey;

class Ai {
  static bool get hasKey => _geminiKey.isNotEmpty;
  static const _models = ['gemini-2.5-flash', 'gemini-2.0-flash'];

  // Ücretsiz plan sınırına çarpmamak için günlük yumuşak sınır (bu telefonda)
  static const dailyCap = 220;
  static int _day = 0;
  static int _count = 0;
  static int get usedToday => _count;
  static bool _quotaOk() {
    final d = DateTime.now().millisecondsSinceEpoch ~/ 86400000;
    if (d != _day) {
      _day = d;
      _count = 0;
    }
    return _count < dailyCap;
  }

  /// Sadece metin gönderir.
  static Future<String?> chat(String prompt) => ask(prompt, const []);

  /// Bir metin + birkaç JPEG gönderir, kısa cevabı döner (olmazsa null).
  static Future<String?> ask(String prompt, List<Uint8List> jpgs) async {
    if (!hasKey || !_quotaOk()) return null;
    _count++;
    final parts = <Map<String, dynamic>>[
      {'text': prompt}
    ];
    for (final j in jpgs) {
      parts.add({
        'inline_data': {'mime_type': 'image/jpeg', 'data': base64Encode(j)}
      });
    }
    final body = jsonEncode({
      'contents': [
        {'parts': parts}
      ]
    });
    for (final m in _models) {
      try {
        final r = await http
            .post(
              Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent?key=$_geminiKey'),
              headers: {'Content-Type': 'application/json'},
              body: body,
            )
            .timeout(const Duration(seconds: 25));
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          final t = j['candidates'][0]['content']['parts'][0]['text'];
          if (t is String && t.trim().isNotEmpty) return t.trim();
        }
      } catch (_) {}
    }
    return null;
  }
}
