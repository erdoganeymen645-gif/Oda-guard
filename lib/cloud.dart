import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

const kPort = 8765;

/// KAMERA TELEFONU: küçük bir web sunucusu çalıştırır.
/// Panel telefonu aynı Wi-Fi üzerinden ona bağlanır. Oda kodu ortak şifredir.
class Cloud {
  final String room;
  Cloud(this.room);

  HttpServer? _server;
  final List<Map<String, dynamic>> _events = [];
  int _nextId = 1;
  String? _live;
  final _cmds = StreamController<(String, String)>.broadcast();

  /// Telefonun Wi-Fi IP adresi (panele bunu yazacaksın).
  static Future<String?> localIp() async {
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    ifaces.sort((a, b) => (b.name.startsWith('wlan') ? 1 : 0)
        .compareTo(a.name.startsWith('wlan') ? 1 : 0));
    for (final i in ifaces) {
      for (final a in i.addresses) {
        if (!a.isLoopback) return a.address;
      }
    }
    return null;
  }

  /// Fotoğrafı küçültüp base64 yapar.
  static String? compressJpg(Uint8List bytes,
      {int width = 640, int quality = 60}) {
    final d = img.decodeJpg(bytes);
    if (d == null) return null;
    final r = img.copyResize(d, width: width);
    return base64Encode(img.encodeJpg(r, quality: quality));
  }

  void _add(String type, String text, String? photo) {
    _events.add({
      'id': _nextId++,
      'type': type,
      'text': text,
      'photo': photo,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (_events.length > 100) _events.removeAt(0);
  }

  Future<void> sendEvent(String type, String text, {String? photoPath}) async {
    String? photo;
    if (photoPath != null) {
      photo = compressJpg(await File(photoPath).readAsBytes());
    }
    _add(type, text, photo);
  }

  Future<void> sendEventB64(String type, String text, String photoB64) async =>
      _add(type, text, photoB64);

  Future<void> setLiveFrame(String base64Jpg) async => _live = base64Jpg;

  /// Sunucuyu başlatır, panelden gelen komutları [onCommand]'a verir.
  StreamSubscription listenCommands(
      void Function(String type, String text) onCommand) {
    _start();
    return _cmds.stream.listen((c) => onCommand(c.$1, c.$2));
  }

  Future<void> _start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.anyIPv4, kPort);
    _server!.listen((req) async {
      try {
        if (req.headers.value('x-room') != room) {
          req.response.statusCode = 403;
        } else {
          req.response.headers.contentType = ContentType.json;
          final path = req.uri.path;
          if (path == '/events') {
            final since =
                int.tryParse(req.uri.queryParameters['since'] ?? '0') ?? 0;
            final list =
                _events.where((e) => (e['id'] as int) > since).toList();
            req.response.write(jsonEncode(list.reversed.toList()));
          } else if (path == '/live') {
            req.response.write(jsonEncode({'frame': _live}));
          } else if (path == '/command' && req.method == 'POST') {
            final body = jsonDecode(await utf8.decoder.bind(req).join());
            _cmds.add((body['type'] as String, (body['text'] ?? '') as String));
            req.response.write('{"ok":true}');
          } else {
            req.response.statusCode = 404;
          }
        }
      } catch (_) {
        req.response.statusCode = 500;
      }
      await req.response.close();
    });
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}

/// PANEL TELEFONU: kamera telefonuna bağlanır.
class PanelClient {
  final String host;
  final String room;
  PanelClient(this.host, this.room);

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.http('$host:$kPort', path, q);
  Map<String, String> get _h => {'x-room': room};
  static const _t = Duration(seconds: 5);

  /// [since]'den yeni olaylar (en yeni başta).
  Future<List<Map<String, dynamic>>> events(int since) async {
    final r =
        await http.get(_u('/events', {'since': '$since'}), headers: _h).timeout(_t);
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return (jsonDecode(r.body) as List).cast<Map<String, dynamic>>();
  }

  Future<String?> live() async {
    final r = await http.get(_u('/live'), headers: _h).timeout(_t);
    if (r.statusCode != 200) return null;
    return jsonDecode(r.body)['frame'] as String?;
  }

  Future<void> sendCommand(String type, {String text = ''}) async {
    await http
        .post(_u('/command'),
            headers: {..._h, 'content-type': 'application/json'},
            body: jsonEncode({'type': type, 'text': text}))
        .timeout(_t);
  }
}
