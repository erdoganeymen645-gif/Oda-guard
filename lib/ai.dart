import 'dart:convert';

import 'package:http/http.dart' as http;

/// Anahtarlar koda yazılmaz, derlerken GitHub secret'tan verilir:
/// --dart-define=GEMINI_API_KEY=...   (isteğe bağlı: --dart-define=GEMINI_MODEL=...)
const _key = String.fromEnvironment('GEMINI_API_KEY');
const _model =
    String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-3.8-flash');

class Ai {
  static bool get enabled => _key.isNotEmpty;

  // Model adı geçersizse (404) sıradakini dener.
  static const _fallbacks = ['gemini-3.7-flash', 'gemini-3.6-flash', 'gemini-2.5-flash'];

  static Future<String?> _call(Map<String, dynamic> body) async {
    for (final m in {_model, ..._fallbacks}) {
      try {
        final r = await http
            .post(
              Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent'),
              headers: {
                'content-type': 'application/json',
                'x-goog-api-key': _key,
              },
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 25));
        if (r.statusCode == 404) continue;
        if (r.statusCode != 200) return null;
        final parts =
            jsonDecode(r.body)['candidates']?[0]?['content']?['parts'] as List?;
        final t = parts?.map((p) => p['text'] ?? '').join(' ').trim();
        return (t == null || t.isEmpty) ? null : t;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static const _describePrompt =
      'Bu görüntü bir ev odasındaki güvenlik kamerasından. Görüneni en fazla 2 '
      'cümleyle, Türkçe ve tarafsız anlat: kaç kişi var (çocuk/yetişkin), ne '
      'yapıyorlar, bir eşya düşmüş, kırılmış ya da yerinden oynamış gibi görünüyor '
      'mu. Tek bir kareden niyet anlaşılamaz: kazara mı kasten mi diye tahmin '
      'yürütme, suçlama yapma, sadece görüleni yaz. Emin değilsen "emin olunamıyor" de.';

  /// Fotoğrafı (base64 jpeg) tarafsızca tarif eder.
  static Future<String?> describe(String photoB64) => _call({
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': _describePrompt},
              {
                'inline_data': {'mime_type': 'image/jpeg', 'data': photoB64}
              },
            ],
          }
        ],
      });

  /// Çocukla kısa sohbet. [history]: {'role': 'user'|'model', 'text': ...}
  static Future<String?> chat(List<Map<String, String>> history,
      {String name = '', int? age}) {
    final who = name.isEmpty ? 'bir çocuk' : '$name adında bir çocuk';
    final ageText = age == null ? '' : ' ($age yaşında)';
    final sys = 'Sen bir ev odasının neşeli, nazik ve güvenli yardımcısısın. '
        'Karşındaki $who$ageText. Türkçe konuş, en fazla 2 kısa cümle kur, yaşına '
        'uygun ve sıcak ol. Çocuktan adres, telefon numarası ya da başka kişisel '
        'bilgi isteme. Korkutucu, kırıcı ya da uygunsuz bir şey söyleme. Eşyalara '
        'zarar vermemeyi gerekirse nazikçe hatırlat. Çocuk hikaye isterse kısa ve '
        'masum bir hikaye anlat.';
    return _call({
      'systemInstruction': {
        'parts': [
          {'text': sys}
        ]
      },
      'contents': [
        for (final h in history)
          {
            'role': h['role'],
            'parts': [
              {'text': h['text']}
            ],
          }
      ],
    });
  }
}
