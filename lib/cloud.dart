import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

/// JSON'u sadece ASCII karakterlerle yazar (HTTP başlığında güvenle gider).
String _asciiJson(Object o) {
  final s = jsonEncode(o);
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    if (u < 127) {
      b.writeCharCode(u);
    } else {
      b.write('\\u${u.toRadixString(16).padLeft(4, '0')}');
    }
  }
  return b.toString();
}

/// Son ntfy hatası (ör. 429 = günlük mesaj kotası doldu). Panelde gösterilir.
String? ntfyError;

int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// ntfy.sh konusunu canlı dinler (kopunca kendini yeniden bağlar).
class NtfyStream {
  final String topic;
  final void Function(Map<String, dynamic> m) onMessage;
  int _since;
  bool _stop = false;
  http.Client? _client;
  final _seen = <String>{};

  NtfyStream(this.topic, this.onMessage, {required int sinceSec})
      : _since = sinceSec;

  void start() {
    _run();
  }

  void stop() {
    _stop = true;
    _client?.close();
  }

  Future<void> _run() async {
    while (!_stop) {
      final c = http.Client();
      _client = c;
      try {
        final req = http.Request(
            'GET', Uri.https('ntfy.sh', '/$topic/json', {'since': '$_since'}));
        final res = await c.send(req);
        if (res.statusCode != 200) {
          ntfyError = 'ntfy ${res.statusCode}';
        } else {
          ntfyError = null;
          final lines = res.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(const Duration(seconds: 120));
          await for (final line in lines) {
            if (_stop) break;
            if (line.trim().isEmpty) continue;
            final m = jsonDecode(line);
            if (m is! Map<String, dynamic>) continue;
            if (m['event'] != 'message') continue;
            final id = m['id'] as String? ?? '';
            if (!_seen.add(id)) continue;
            final t = m['time'];
            if (t is int && t > _since) _since = t;
            onMessage(m);
          }
        }
      } catch (_) {
        // bağlantı koptu, aşağıda yeniden denenir
      } finally {
        c.close();
      }
      if (!_stop) {
        await Future.delayed(
            Duration(seconds: ntfyError == null ? 3 : 20)); // hata varsa seyrek dene
      }
    }
  }
}

/// İki telefon aynı "oda kodu" ile ücretsiz ntfy.sh üzerinden konuşur:
/// <konu>      -> insan okuyabilir bildirimler (ntfy uygulamasına düşer)
/// <konu>-ev   -> kamera telefonundan panele olaylar (fotoğraf ekli olabilir)
/// <konu>-cmd  -> panelden kamera telefonuna komutlar
/// <konu>-live -> canlı kare
class Cloud {
  final String room;
  Cloud(this.room);

  /// Panel telefonunda ntfy uygulamasında bu konuya abone olunur.
  String get ntfyTopic =>
      'odaguard-${room.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '')}';

  /// Telefona bildirim gönderir (uygulama kapalıyken de gelir).
  Future<void> notify(String text) async {
    try {
      await http.post(
        Uri.https('ntfy.sh', '/$ntfyTopic'),
        headers: {'Title': 'Oda Guard', 'Priority': 'high', 'Tags': 'rotating_light'},
        body: text,
      );
    } catch (_) {}
  }

  /// Fotoğrafı küçültüp JPEG bayt dizisi yapar.
  static Uint8List? compressJpg(Uint8List bytes,
      {int width = 640, int quality = 60}) {
    final d = img.decodeJpg(bytes);
    if (d == null) return null;
    final r = img.copyResize(d, width: width);
    return img.encodeJpg(r, quality: quality);
  }

  static Map<String, dynamic>? decodeMeta(Map<String, dynamic> m) {
    try {
      final d = jsonDecode(m['message'] as String);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _publish(String suffix, Map<String, dynamic> meta,
      {Uint8List? photo}) async {
    final uri = Uri.https('ntfy.sh', '/$ntfyTopic$suffix');
    final msg = _asciiJson(meta);
    try {
      final res = photo == null
          ? await http.post(uri, body: msg)
          : await http.put(uri,
              headers: {'X-Message': msg, 'Filename': 'kare.jpg'}, body: photo);
      ntfyError = res.statusCode == 200 ? null : 'ntfy ${res.statusCode}';
    } catch (_) {
      ntfyError = 'internet yok';
    }
  }

  Future<void> sendEvent(String type, String text, {String? photoPath}) async {
    Uint8List? photo;
    if (photoPath != null) {
      photo = compressJpg(await File(photoPath).readAsBytes());
    }
    await _publish('-ev', {'t': type, 'x': text}, photo: photo);
  }

  Future<void> sendEventB64(String type, String text, String photoB64) =>
      _publish('-ev', {'t': type, 'x': text}, photo: base64Decode(photoB64));

  Future<void> sendCommand(String type, {String text = ''}) =>
      _publish('-cmd', {'t': type, 'x': text});

  Future<void> setLiveFrame(String base64Jpg) =>
      _publish('-live', {'t': 'live'}, photo: base64Decode(base64Jpg));

  /// Panel: olayları dinler (son ~12 saatlik geçmiş dahil).
  NtfyStream listenEvents(void Function(Map<String, dynamic> m) on,
      {required int sinceSec}) {
    return NtfyStream('$ntfyTopic-ev', on, sinceSec: sinceSec)..start();
  }

  /// Panel: canlı kareleri dinler.
  NtfyStream listenLive(void Function(Map<String, dynamic> m) on) {
    return NtfyStream('$ntfyTopic-live', on, sinceSec: _nowSec())..start();
  }

  /// Kamera telefonu komutları dinler. Eski komutlar atlanır.
  NtfyStream listenCommands(
      void Function(String type, String text) onCommand) {
    return NtfyStream('$ntfyTopic-cmd', (m) {
      final d = decodeMeta(m);
      if (d != null) onCommand('${d['t'] ?? ''}', '${d['x'] ?? ''}');
    }, sinceSec: _nowSec())
      ..start();
  }
}
