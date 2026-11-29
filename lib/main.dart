import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:noise_meter/noise_meter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ai.dart';
import 'cloud.dart';
import 'faces.dart';
import 'lock.dart';
import 'panel.dart';
import 'welcome.dart';

late List<CameraDescription> cameras;

const _ownerName = 'Eymen';

const _entryPrompt =
    'Bu görüntü bir ev odasındaki güvenlik kamerasından. Görüneni 1-2 cümleyle '
    'tarafsız anlat: kaç kişi var (çocuk/yetişkin), ne yapıyorlar, kapı açık mı, '
    'bir eşya düşmüş ya da yerinden oynamış gibi görünüyor mu. Tek kareden niyet '
    'anlaşılamaz: kazara mı kasten mi diye tahmin yürütme, suçlama yapma, sadece '
    'görüleni yaz.';

String _guardPromptFor(String who) =>
    'Bu bir ev odasındaki kamera karesi.$who Oda sahibinin kuralları: çekmece, dolap '
    've bilgisayara dokunulmaz, eşyalara zarar verilmez. Karede kural ihlali ya da '
    'tehlike var mı (eşya düşmüş/kırılmış, çekmece veya dolap açık, bilgisayara '
    'dokunuluyor, tırmanma gibi)? Tek kareden niyet tahmin etme, suçlama yapma, '
    "sadece görüleni yaz. Cevabı şu biçimde ver: 'UYARI: <tek cümle>' ya da "
    "'TAMAM: <çocuğun ne yaptığını anlatan tek kısa günlük notu, örneğin lego ile oynuyor>'. "
    "Odada kimse yoksa 'TAMAM: odada kimse görünmüyor' yaz.";

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  cameras = await availableCameras();
  runApp(MaterialApp(
    title: 'Oda Guard',
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
    home: const LockGate(),
  ));
}

// Parmak izi / PIN kilidi
class LockGate extends StatefulWidget {
  const LockGate({super.key});

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> {
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    _try();
  }

  Future<void> _try() async {
    final ok = await Lock.unlock();
    if (mounted) setState(() => _ok = ok);
  }

  @override
  Widget build(BuildContext context) => _ok
      ? const RoleScreen()
      : Scaffold(
          body: Center(
            child: FilledButton.icon(
              icon: const Icon(Icons.lock),
              label: const Text('Kilidi aç'),
              onPressed: _try,
            ),
          ),
        );
}

// ---------------------------------------------------------------- Rol seçimi
class RoleScreen extends StatefulWidget {
  const RoleScreen({super.key});

  @override
  State<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends State<RoleScreen> {
  final _room = TextEditingController();

  void _go(Widget Function(String room) build) {
    final code = _room.text.trim();
    if (code.length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Oda kodu en az 10 karakter olsun (iki telefonda aynı, harf/rakam).')));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => build(code)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Oda Guard v11d')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _room,
              decoration: const InputDecoration(
                  labelText: 'Oda kodu (iki telefonda aynı, tahmin edilmesi zor olsun)'),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              icon: const Icon(Icons.videocam),
              label: const Text('Kamera telefonu (eski telefon)'),
              onPressed: () => _go((r) => CameraScreen(room: r)),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              icon: const Icon(Icons.dashboard),
              label: const Text('Panel (benim telefonum)'),
              onPressed: () => _go((r) => PanelScreen(room: r)),
            ),
          ],
        ),
      ),
    );
  }
}

// Canlı akışa bağlı panel (yerel ağ, MJPEG)
class _LiveClient {
  final HttpResponse res;
  bool pending = false; // önceki kare henüz gitmediyse yenisi atlanır (yavaş ağda birikmez)
  _LiveClient(this.res);
}

// ----------------------------------------------------------- Kamera telefonu
class CameraScreen extends StatefulWidget {
  final String room;
  const CameraScreen({super.key, required this.room});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  CameraController? _controller;
  final _player = AudioPlayer();
  final _welcome = Welcome();
  late final Cloud _cloud = Cloud(widget.room);
  NtfyStream? _cmdSub;
  Timer? _beatTimer;
  Timer? _guardTimer;
  final List<String> _events = [];

  int _camIndex = 0;
  bool _torchOn = false;
  bool _guardOn = true;
  bool _welcomeMode = true; // açıkken algılamada alarm yerine karşılama çalışır
  bool _live = false; // panel canlı izlemeyi açtı mı
  bool _alarmEnabled = true;
  bool _aiOn = true;
  bool _voiceOn = true; // kural ihlalinde sesli uyarı
  bool _diaryOn = true; // çocuk günlüğü (yapay zeka notları)
  ChildRecord? _childRec; // odadaki son karşılanan çocuk
  DateTime _childAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastDiary;
  DateTime _lastVoiceWarn = DateTime.fromMillisecondsSinceEpoch(0);
  int _warnStreak = 0;
  String _mode = 'Misafir';
  static const _modes = ['Misafir', 'Nöbetçi', 'Kırmızı alarm', 'Hayalet', 'Gözcü', 'Uyku'];
  DateTime? _heykelUntil;
  bool _heykelMoved = false;
  Uint8List? _baseline;
  void Function(CameraImage)? _snapAction; // bir sonraki kareyle çalışır

  double _zoom = 1, _minZoom = 1, _maxZoom = 1;

  // Hareket algılama: küçük gri ızgara (çözünürlükten bağımsız, hafif)
  static const _gridW = 64, _gridH = 48;
  Uint8List? _grid;
  static const _gw = 8, _gh = 6; // ısı haritası ızgarası
  final List<int> _heat = List.filled(48, 0);
  double _sensitivity = 12; // düşük = daha hassas

  StreamSubscription<NoiseReading>? _noiseSub;
  DateTime _lastNoise = DateTime.fromMillisecondsSinceEpoch(0);
  static const _noiseDb = 85.0; // bunun üstü "ani yüksek ses"

  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastLive = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastRemote = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSnap = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastMotionAt = DateTime.fromMillisecondsSinceEpoch(0);
  Uint8List? _snapJpeg; // yapay zeka için son kare
  Uint8List? _liveJpeg; // yerel ağdan akıcı canlı izleme için son kare
  HttpServer? _server;
  final List<_LiveClient> _clients = [];
  int _liveGapMs = 40; // en sık ~25 kare/sn; asıl hızı dönüştürme süresi belirler
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _welcome.init();
    _welcome.onLog = (t) => _cloud.sendEvent('oyun', t);
    _cmdSub = _cloud.listenCommands(_onCommand);
    _cloud.sendEvent('nabiz', 'ok');
    _beatTimer = Timer.periodic(
        const Duration(minutes: 10), (_) => _cloud.sendEvent('nabiz', 'ok'));
    _guardTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _aiCheck());
    _init();
  }

  Future<void> _init() async {
    await [Permission.camera, Permission.microphone].request();
    await _controller?.dispose();
    final c = CameraController(
      cameras[_camIndex],
      ResolutionPreset.high,
      enableAudio: false, // mikrofonu konuşma tanıma kullanıyor
      imageFormatGroup: ImageFormatGroup.nv21, // Android (ML Kit uyumlu)
    );
    await c.initialize();
    try {
      _minZoom = await c.getMinZoomLevel();
      _maxZoom = await c.getMaxZoomLevel();
      _zoom = _minZoom;
    } catch (_) {}
    _controller = c;
    _grid = null;
    await c.startImageStream(_onFrame);
    _startNoise();
    if (mounted) setState(() {});
  }

  // Panelden gelen komutlar
  void _onCommand(String type, String text) {
    switch (type) {
      case 'ping': // panel açıldı: hemen "buradayım" de ve yerel adresi tekrar yolla
        _cloud.sendEvent('nabiz', 'ok');
        _startLan();
        break;
      case 'torch':
        _toggleTorch();
        break;
      case 'alarm':
        _player.play(AssetSource('alarm.wav'));
        break;
      case 'alarm_stop':
        _player.stop();
        break;
      case 'say':
        _welcome.say(text);
        break;
      case 'live_on':
        _live = true;
        _startLan();
        break;
      case 'live_off':
        _live = false;
        _closeClients();
        break;
      case 'mode':
        _applyMode(text);
        break;
      case 'game_heykel':
        _playHeykel();
        break;
      case 'game_yalan':
        _playYalan();
        break;
      case 'baseline':
        _saveBaseline();
        break;
      case 'compare':
        _compare();
        break;
      case 'heatmap':
        _sendHeatmap();
        break;
      case 'zoom_in':
        _setZoom(_zoom + 0.5);
        break;
      case 'zoom_out':
        _setZoom(_zoom - 0.5);
        break;
      case 'enroll':
        _enrollOwner();
        break;
      case 'ask':
        unawaited(_askRoom(text));
        break;
      case 'game_bilmece':
        unawaited(_runVoice(() => _welcome.riddle(_child)));
        break;
      case 'game_20soru':
        unawaited(_runVoice(() => _welcome.twentyQ(_child)));
        break;
      case 'game_sayi':
        unawaited(_runVoice(() => _welcome.numberGame(_child)));
        break;
    }
  }

  void _onFrame(CameraImage ci) {
    if (_busy) return;
    final now = DateTime.now();

    // Canlı izleme: yerel ağda ~6 kare/sn, internetten 6 sn'de bir
    if (_live && now.difference(_lastLive).inMilliseconds >= _liveGapMs) {
      _lastLive = now;
      _pushLive(ci, now);
    }
    // Yapay zeka için ~10 sn'de bir renkli kare
    if (_aiOn && now.difference(_lastSnap).inSeconds >= 10) {
      _lastSnap = now;
      _snapJpeg = _colorJpeg(ci, 640, 65);
    }

    if (now.difference(_lastCheck).inMilliseconds < 300) return;
    _lastCheck = now;

    final snap = _snapAction;
    if (snap != null) {
      _snapAction = null;
      snap(ci);
    }

    final heykel = _heykelUntil != null && now.isBefore(_heykelUntil!);
    if (!_guardOn && !heykel) return;

    // Hareket algılama: küçük ızgara üzerinde kareler arası parlaklık farkı
    final y = ci.planes[0].bytes;
    final stride = ci.planes[0].bytesPerRow;
    final fw = ci.width, fh = ci.height;
    final grid = Uint8List(_gridW * _gridH);
    for (var gy = 0; gy < _gridH; gy++) {
      final row = gy * fh ~/ _gridH;
      for (var gx = 0; gx < _gridW; gx++) {
        final idx = row * stride + gx * fw ~/ _gridW;
        grid[gy * _gridW + gx] = idx < y.length ? y[idx] : 0;
      }
    }
    final prev = _grid;
    _grid = grid;
    if (prev == null) return;

    var sum = 0;
    for (var gy = 0; gy < _gridH; gy++) {
      for (var gx = 0; gx < _gridW; gx++) {
        final i = gy * _gridW + gx;
        final d = (grid[i] - prev[i]).abs();
        sum += d;
        if (d > 25) {
          _heat[(gy * _gh ~/ _gridH) * _gw + (gx * _gw ~/ _gridW)]++;
        }
      }
    }
    final avg = sum / (_gridW * _gridH);
    if (avg > _sensitivity * 0.6) _lastMotionAt = now;
    if (heykel) {
      if (avg > _sensitivity) _heykelMoved = true;
      return;
    }
    if (!_guardOn) return;
    if (avg > _sensitivity && now.difference(_lastTrigger).inSeconds > 15) {
      _lastTrigger = now;
      _trigger(avg);
    }
  }

  // Telefon ağındaki adres (yerel ağ canlı izleme için)
  Future<void> _startLan() async {
    try {
      if (_server == null) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 8080, shared: true);
        _server!.listen(_serve);
      }
      // Wi-Fi adresi ve (varsa) Tailscale 100.x adresi: panel hangisi çalışırsa onu kullanır
      final ips = <String>[];
      for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in ni.addresses) {
          if (a.isLoopback) continue;
          if (ni.name.startsWith('wlan')) {
            ips.insert(0, a.address);
          } else {
            ips.add(a.address);
          }
        }
      }
      if (ips.isNotEmpty) {
        await _cloud.sendEvent('ip', ips.map((a) => 'http://$a:8080').join(','));
      }
    } catch (_) {}
  }

  void _serve(HttpRequest req) {
    // /stream: kesintisiz MJPEG akışı (akıcı canlı video)
    if (req.uri.path == '/stream') {
      final res = req.response;
      res.bufferOutput = false;
      res.headers.set('Content-Type', 'multipart/x-mixed-replace; boundary=frame');
      res.headers.set('Cache-Control', 'no-cache');
      final c = _LiveClient(res);
      _clients.add(c);
      res.done.then((_) => _clients.remove(c), onError: (_) => _clients.remove(c));
      return;
    }
    // /frame: tek kare (yedek)
    final j = _liveJpeg;
    if (j == null) {
      req.response.statusCode = 204;
    } else {
      req.response.headers.contentType = ContentType('image', 'jpeg');
      req.response.add(j);
    }
    req.response.close();
  }

  void _broadcast(Uint8List jpg) {
    final head = utf8.encode(
        '--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${jpg.length}\r\n\r\n');
    final tail = utf8.encode('\r\n');
    for (final c in List.of(_clients)) {
      if (c.pending) continue;
      c.pending = true;
      try {
        c.res.add(head);
        c.res.add(jpg);
        c.res.add(tail);
        c.res.flush().then((_) => c.pending = false,
            onError: (_) => _clients.remove(c));
      } catch (_) {
        _clients.remove(c);
      }
    }
  }

  void _closeClients() {
    for (final c in List.of(_clients)) {
      try {
        c.res.close();
      } catch (_) {}
    }
    _clients.clear();
  }

  // Yerel ağda panel bağlıysa akıcı kare akıtır (kare dönüştürme ayrı iş parçacığında,
  // arayüz takılmaz); değilse internetten 6 sn'de bir küçük kare gider.
  bool _liveJob = false;
  int _liveW = 640;

  void _pushLive(CameraImage ci, DateTime now) {
    if (_liveJob) return; // önceki kare daha bitmedi
    final lan = _clients.isNotEmpty;
    if (!lan && now.difference(_lastRemote).inSeconds < 6) return;
    final fr = _frameArgs(ci, lan ? _liveW : 320, lan ? 60 : 55);
    if (fr == null) return;
    _liveJob = true;
    final sw = Stopwatch()..start();
    Isolate.run(() => _encodeFr(fr)).then((jpg) {
      _liveJob = false;
      if (jpg == null || !_live) return;
      _liveJpeg = jpg;
      if (_clients.isNotEmpty) {
        _broadcast(jpg);
      } else if (DateTime.now().difference(_lastRemote).inSeconds >= 6) {
        _lastRemote = DateTime.now();
        _cloud.setLiveFrame(base64Encode(jpg));
      }
      // Telefon yavaşsa çözünürlüğü düşür, hızlıysa yükselt
      _liveW = sw.elapsedMilliseconds > 160 ? 426 : 640;
    }, onError: (_) {
      _liveJob = false;
    });
  }

  _Fr? _frameArgs(CameraImage ci, int width, int quality) {
    try {
      final w = ci.width, h = ci.height;
      final stride = ci.planes[0].bytesPerRow;
      return _Fr(
        Uint8List.fromList(ci.planes[0].bytes), // kare bu çağrıdan sonra geçersiz olur
        w,
        h,
        stride,
        ci.planes.length == 1,
        width,
        quality,
        _controller!.description.sensorOrientation,
      );
    } catch (_) {
      return null;
    }
  }

  /// NV21 kareyi küçültüp renkli JPEG yapar (yapay zeka karesi için, aynı iş parçacığında).
  Uint8List? _colorJpeg(CameraImage ci, int width, int quality) {
    final f = _frameArgs(ci, width, quality);
    return f == null ? null : _encodeFr(f);
  }

  Future<String> _ownerPath() async =>
      '${(await getApplicationDocumentsDirectory()).path}/owner.jpg';

  Future<bool> _isOwner(String photoPath) async {
    if (!_aiOn || !Ai.hasKey) return false;
    try {
      final f = File(await _ownerPath());
      if (!await f.exists()) return false;
      final a = Cloud.compressJpg(await f.readAsBytes(), width: 512);
      final b = Cloud.compressJpg(await File(photoPath).readAsBytes(), width: 512);
      if (a == null || b == null) return false;
      final r = await Ai.ask(
          'İlk fotoğraf oda sahibinin kayıtlı yüz fotoğrafı. İkinci fotoğraftaki '
          'kişilerden biri aynı kişi mi? Sadece tek kelime cevap ver: EVET veya HAYIR.',
          [a, b]);
      return r != null && r.toUpperCase().contains('EVET');
    } catch (_) {
      return false;
    }
  }

  Future<void> _describeEntry(String photoPath) async {
    try {
      final b = Cloud.compressJpg(await File(photoPath).readAsBytes(), width: 640);
      if (b == null) return;
      final r = await Ai.ask(_entryPrompt, [b]);
      if (r != null) {
        await _cloud.sendEvent('yapay zeka', r, photoPath: photoPath);
      }
    } catch (_) {}
  }

  ChildRecord? get _child =>
      (_childRec != null && DateTime.now().difference(_childAt).inMinutes < 45)
          ? _childRec
          : null;

  // Kameradan o an taze bir renkli kare alır (olmazsa son kareyi verir)
  Future<Uint8List?> _freshJpeg() async {
    final done = Completer<Uint8List?>();
    _snapAction = (ci) {
      if (!done.isCompleted) done.complete(_colorJpeg(ci, 640, 70));
    };
    return done.future
        .timeout(const Duration(seconds: 4), onTimeout: () => null);
  }

  // Panelden "odaya sor": kare çek, Gemini'ye sor, cevabı panele yaz
  Future<void> _askRoom(String q) async {
    final question = q.trim();
    if (question.isEmpty) return;
    if (!Ai.hasKey) {
      _cloud.sendEvent('cevap', 'Yapay zeka anahtarı yok, soru cevaplanamadı.');
      return;
    }
    final jpg = await _freshJpeg() ?? _snapJpeg;
    if (jpg == null) {
      _cloud.sendEvent('cevap', 'Kameradan kare alınamadı, tekrar dene.');
      return;
    }
    final c = _child;
    final who = c == null || c.name.isEmpty ? '' : ' Odadaki çocuğun adı ${c.name}.';
    final r = await Ai.ask(
        'Bu bir ev odasındaki kamera karesi.$who Oda sahibi soruyor: "$question". '
        'Sadece karede gördüğüne dayanarak kısa Türkçe cevap ver (en fazla 3 cümle). '
        'Görmediğin ya da emin olmadığın şeyi söyleme, "karede net görünmüyor" de. '
        'Kişilerin niyetini tahmin etme, suçlama yapma.',
        [jpg]);
    await _cloud.sendEventB64(
        'cevap',
        'Soru: $question\nCevap: ${r ?? "Cevap alınamadı (günlük yapay zeka sınırı dolmuş olabilir)."}',
        base64Encode(jpg));
  }

  // Dinleme gerektiren oyunlar: mikrofonu konuşma tanımaya bırakır
  Future<void> _runVoice(Future<void> Function() f) async {
    if (_busy) return;
    _busy = true;
    _stopNoise();
    try {
      await f();
    } catch (_) {
    } finally {
      _grid = null;
      _startNoise();
      _busy = false;
    }
  }

  // Kural ihlalinde sesli uyarı: küçüğe nazik, büyüğe adıyla; üst üste ikinci
  // uyarıda (7 yaş üstü) kısa siren.
  Future<void> _voiceWarning() async {
    if (!_voiceOn || _busy) return;
    final now = DateTime.now();
    final since = now.difference(_lastVoiceWarn).inSeconds;
    if (since < 60) return;
    _warnStreak = since < 150 ? _warnStreak + 1 : 1;
    _lastVoiceWarn = now;
    final c = _child;
    final n = c == null || c.name.isEmpty ? '' : '${c.name}, ';
    final age = c?.age;
    final big = age != null && age >= 7;
    await _welcome.say(big
        ? '${n}eşyalara dikkat et. Kuralları konuşmuştuk.'
        : '${n}eşyalara dikkat edelim, tamam mı?');
    if (big && _warnStreak >= 2 && _alarmEnabled) {
      await _player.play(AssetSource('alarm.wav'));
      await Future.delayed(const Duration(seconds: 4));
      await _player.stop();
    }
  }

  // Çocuk odadayken ~30 sn'de bir yapay zeka kural/tehlike kontrolü + günlük notu
  Future<void> _aiCheck() async {
    if (!_aiOn || !Ai.hasKey || _busy || !_guardOn) return;
    final now = DateTime.now();
    if (now.difference(_lastMotionAt).inSeconds > 40) return;
    final jpg = _snapJpeg;
    if (jpg == null || now.difference(_lastSnap).inSeconds > 15) return;
    final c = _child;
    final who = c == null || c.name.isEmpty
        ? ''
        : ' Odadaki çocuğun adı ${c.name}, notta adını kullanabilirsin.';
    final r = await Ai.ask(_guardPromptFor(who), [jpg]);
    if (r == null) return;
    if (r.toUpperCase().startsWith('UYARI')) {
      final t = r.replaceFirst(RegExp(r'^UYARI:?\s*', caseSensitive: false), '');
      _cloud.sendEventB64('uyarı', t, base64Encode(jpg));
      _cloud.notify('Uyarı: $t');
      if (mounted) setState(() => _events.insert(0, 'Uyarı: $t'));
      unawaited(_voiceWarning());
    } else {
      _warnStreak = 0;
      if (!_diaryOn) return;
      var t = r.replaceFirst(RegExp(r'^TAMAM:?\s*', caseSensitive: false), '').trim();
      final low = t.toLowerCase();
      if (t.isEmpty || low.contains('kimse')) return; // boş oda not edilmez
      if (t.length > 200) t = t.substring(0, 200);
      if (t == _lastDiary) return;
      _lastDiary = t;
      _cloud.sendEvent('günlük', t);
    }
  }

  // Sahibin yüzünü kaydeder (panelden "Beni tanıt")
  Future<void> _enrollOwner() async {
    if (_busy || _controller == null) return;
    _busy = true;
    _stopNoise();
    final c = _controller!;
    try {
      await c.stopImageStream();
      await _welcome.say('Kameraya bak, yüzünü kaydediyorum. Üç, iki, bir.');
      final shots = <String>[];
      for (var i = 0; i < 3; i++) {
        final f = await c.takePicture();
        shots.add(f.path);
        await Future.delayed(const Duration(milliseconds: 700));
      }
      final best = await Faces.pickBest(shots);
      if (best.faces == 0) {
        await _welcome.say('Yüz göremedim, tekrar dene.');
        await _cloud.sendEvent('tanıtma', 'Yüz bulunamadı, tekrar dene.');
      } else {
        await File(best.path).copy(await _ownerPath());
        await _welcome.say('Tamam, seni tanıdım $_ownerName.');
        await _cloud.sendEvent('tanıtma', 'Sahip yüzü kaydedildi',
            photoPath: best.path);
      }
    } catch (e) {
      _cloud.sendEvent('tanıtma', 'Hata: $e');
    } finally {
      _grid = null;
      try {
        await c.startImageStream(_onFrame);
      } catch (_) {}
      _startNoise();
      _busy = false;
    }
  }

  Future<void> _trigger(double score) async {
    _busy = true;
    _cloud.notify(_welcomeMode
        ? 'Odaya biri girdi, karşılama başladı.'
        : 'Odada hareket algılandı.');
    _stopNoise(); // karşılamada mikrofonu konuşma tanıma kullanır
    final c = _controller!;
    try {
      await c.stopImageStream();
      if (!_welcomeMode && _alarmEnabled) {
        await _player.play(AssetSource('alarm.wav'));
      }
      if (_mode == 'Kırmızı alarm' && !_torchOn) await _toggleTorch();
      final shot = await c.takePicture();
      final dir = await getApplicationDocumentsDirectory();
      final path =
          '${dir.path}/olay_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(shot.path).copy(path);
      final t = TimeOfDay.now().format(context);

      if (_aiOn && Ai.hasKey) unawaited(_describeEntry(path));

      if (_welcomeMode) {
        if (await _isOwner(path)) {
          await _welcome.say('Hoş geldin $_ownerName!');
          if (mounted) setState(() => _events.insert(0, '$t  $_ownerName göründü'));
          await _cloud.sendEvent('sahip', '$_ownerName göründü (yüz eşleşti)',
              photoPath: path);
          _cloud.notify('$_ownerName odaya girdi (yüz eşleşti).');
        } else {
          // Soruları sorarken birkaç kare çek, en iyi portreyi seç
          final shots = <String>[path];
          final r = await _welcome.run(snap: () async {
            try {
              final f = await c.takePicture();
              shots.add(f.path);
            } catch (_) {}
          });
          _childRec = r;
          _childAt = DateTime.now();
          final best = await Faces.pickBest(shots);
          final text = '${r.summary}  •  ${best.faces} yüz görüldü';
          if (mounted) setState(() => _events.insert(0, text));
          await _cloud.sendEvent('karşılama', text, photoPath: best.path);
          _cloud.notify('Karşılama tamamlandı, ayrıntı panelde.');
          await _welcome.offerStory(r);
          if (_aiOn && Ai.hasKey) await _welcome.activityMenu(r);
        }
      } else {
        final text = 'Hareket algılandı (skor ${score.toStringAsFixed(1)})';
        if (mounted) setState(() => _events.insert(0, '$t  $text'));
        await _cloud.sendEvent('hareket', text, photoPath: path);
      }
    } catch (e) {
      if (mounted) setState(() => _events.insert(0, 'Hata: $e'));
    } finally {
      _grid = null;
      try {
        await c.startImageStream(_onFrame);
      } catch (_) {}
      _startNoise();
      _busy = false;
    }
  }

  Uint8List _grayOf(CameraImage ci) {
    final w = ci.width, h = ci.height;
    final stride = ci.planes[0].bytesPerRow;
    final y = ci.planes[0].bytes;
    final g = Uint8List(w * h);
    for (var r = 0; r < h; r++) {
      g.setRange(r * w, (r + 1) * w, y, r * stride);
    }
    return g;
  }

  void _applyMode(String m) {
    if (!mounted) return;
    setState(() {
      _mode = m;
      switch (m) {
        case 'Misafir':
          _guardOn = true; _welcomeMode = true; _alarmEnabled = true; _sensitivity = 12;
          break;
        case 'Nöbetçi':
          _guardOn = true; _welcomeMode = false; _alarmEnabled = true; _sensitivity = 8;
          break;
        case 'Kırmızı alarm':
          _guardOn = true; _welcomeMode = false; _alarmEnabled = true; _sensitivity = 6;
          break;
        case 'Hayalet':
          _guardOn = true; _welcomeMode = false; _alarmEnabled = false; _sensitivity = 10;
          break;
        case 'Gözcü':
          _guardOn = false; _welcomeMode = false;
          break;
        case 'Uyku':
          _guardOn = true; _welcomeMode = false; _alarmEnabled = false; _sensitivity = 22;
          break;
      }
      _grid = null;
    });
  }

  Future<void> _playHeykel() async {
    await _welcome.say(
        'Heykel oyunu! Ben üçe kadar sayınca kıpırdamadan donacaksın. Bir, iki, üç, dondu!');
    _heykelMoved = false;
    _heykelUntil = DateTime.now().add(const Duration(seconds: 8));
    await Future.delayed(const Duration(seconds: 8));
    _heykelUntil = null;
    await _welcome.say(_heykelMoved
        ? 'Kıpırdadın! Bu tur kaybettin, bir daha deneyelim mi?'
        : 'Harikasın, hiç kıpırdamadın! Kazandın!');
    _cloud.sendEvent('oyun',
        _heykelMoved ? 'Heykel oyunu: hareket algılandı' : 'Heykel oyunu: kıpırdamadı');
  }

  // Sadece eğlence: gerçek bir ölçüm yapmaz
  Future<void> _playYalan() async {
    await _welcome.say(
        'Yalan makinesi çalışıyor. Bu sadece bir oyun! Kameraya bak ve cevap ver: bugün hiç pırt yaptın mı?');
    await Future.delayed(const Duration(seconds: 4));
    await _welcome.say('Ölçüyorum... bip bip bip...');
    const sonuc = [
      'Sonuç: doğru söylüyor!',
      'Sonuç: şüpheli, bir pırt kokusu aldım!',
      'Sonuç: yalan söylüyor, burnun uzadı!',
    ];
    await _welcome.say(sonuc[DateTime.now().millisecond % sonuc.length]);
  }

  void _saveBaseline() {
    _snapAction = (ci) {
      _baseline = _grayOf(ci);
      _cloud.sendEvent('önce', 'Önce fotoğrafı kaydedildi (karşılaştırma için)');
    };
  }

  void _compare() {
    _snapAction = (ci) {
      final base = _baseline;
      final cur = _grayOf(ci);
      if (base == null || base.length != cur.length) {
        _cloud.sendEvent('karşılaştırma', 'Önce "önce fotoğrafını kaydet" düğmesine bas.');
        return;
      }
      final out = Uint8List(cur.length);
      var changed = 0;
      for (var i = 0; i < cur.length; i++) {
        if ((cur[i] - base[i]).abs() > 40) {
          out[i] = 255;
          changed++;
        } else {
          out[i] = cur[i] ~/ 2;
        }
      }
      var im = img.Image.fromBytes(
          width: ci.width, height: ci.height, bytes: out.buffer, numChannels: 1);
      final rot = _controller!.description.sensorOrientation;
      if (rot != 0) im = img.copyRotate(im, angle: rot);
      im = img.copyResize(im, width: 480);
      final pct = (changed * 100 / cur.length).toStringAsFixed(1);
      _cloud.sendEventB64('karşılaştırma',
          'Önceye göre değişen alan: %$pct (beyaz = değişen)',
          base64Encode(img.encodeJpg(im, quality: 60)));
    };
  }

  void _sendHeatmap() {
    final mx = _heat.reduce((a, b) => a > b ? a : b);
    if (mx == 0) {
      _cloud.sendEvent('ısı haritası', 'Henüz hareket kaydı yok.');
      return;
    }
    const cell = 40;
    var im = img.Image(width: _gw * cell, height: _gh * cell);
    for (var gy = 0; gy < _gh; gy++) {
      for (var gx = 0; gx < _gw; gx++) {
        final t = _heat[gy * _gw + gx] / mx; // 0..1
        final r = (255 * t).round();
        final b = (255 * (1 - t)).round();
        final g = (255 * (1 - (2 * t - 1).abs())).round();
        for (var py = 0; py < cell; py++) {
          for (var px = 0; px < cell; px++) {
            im.setPixelRgb(gx * cell + px, gy * cell + py, r, g, b);
          }
        }
      }
    }
    final rot = _controller!.description.sensorOrientation;
    if (rot != 0) im = img.copyRotate(im, angle: rot);
    _cloud.sendEventB64('ısı haritası', 'Hareket yoğunluğu (kırmızı çok, mavi az)',
        base64Encode(img.encodeJpg(im, quality: 70)));
  }

  // Ani yüksek ses (cam kırılması, bağırma, düşme). Türünü ayırt etmez, sadece şiddete bakar.
  void _startNoise() {
    if (_noiseSub != null) return;
    try {
      _noiseSub = NoiseMeter().noise.listen((r) {
        final now = DateTime.now();
        if (_busy || !_guardOn) return;
        if (r.meanDecibel > _noiseDb && now.difference(_lastNoise).inSeconds > 20) {
          _lastNoise = now;
          final t = 'Ani yüksek ses (${r.meanDecibel.toStringAsFixed(0)} dB)';
          if (mounted) {
            setState(() => _events.insert(0, '${TimeOfDay.now().format(context)}  $t'));
          }
          _cloud.sendEvent('ses', t);
          _cloud.notify(t);
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  void _stopNoise() {
    _noiseSub?.cancel();
    _noiseSub = null;
  }

  void _setZoom(double v) {
    final z = v < _minZoom ? _minZoom : (v > _maxZoom ? _maxZoom : v);
    _controller?.setZoomLevel(z);
    if (mounted) setState(() => _zoom = z);
  }

  Future<void> _toggleTorch() async {
    _torchOn = !_torchOn;
    await _controller?.setFlashMode(_torchOn ? FlashMode.torch : FlashMode.off);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cmdSub?.stop();
    _beatTimer?.cancel();
    _guardTimer?.cancel();
    _closeClients();
    _server?.close(force: true);
    _noiseSub?.cancel();
    _controller?.dispose();
    _player.dispose();
    super.dispose();
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon),
            Text(label, style: const TextStyle(fontSize: 11)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      appBar: AppBar(
          toolbarHeight: 44,
          title: Text('Kamera  •  ${widget.room}',
              style: const TextStyle(fontSize: 16))),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              // Kamera görüntüsü ekranın büyük kısmını kaplar
              Expanded(
                child: Container(
                  color: Colors.black,
                  child: Stack(alignment: Alignment.bottomCenter, children: [
                    Center(
                        child: AspectRatio(
                            aspectRatio: c.value.aspectRatio,
                            child: CameraPreview(c))),
                    if (_maxZoom > _minZoom)
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 4,
                        child: Row(children: [
                          const Icon(Icons.zoom_in, color: Colors.white),
                          Expanded(
                            child: Slider(
                              min: _minZoom,
                              max: _maxZoom,
                              value: _zoom.clamp(_minZoom, _maxZoom).toDouble(),
                              onChanged: _setZoom,
                            ),
                          ),
                        ]),
                      ),
                    if (_busy)
                      const Positioned(
                          top: 8, left: 8, child: Chip(label: Text('Karşılama sürüyor'))),
                  ]),
                ),
              ),
              // Düğmeler altta
              Container(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                constraints:
                    BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.36),
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          _tool(_torchOn ? Icons.flashlight_on : Icons.flashlight_off,
                              'Fener', _toggleTorch),
                          _tool(Icons.cameraswitch, 'Çevir', () {
                            _camIndex = (_camIndex + 1) % cameras.length;
                            _init();
                          }),
                          _tool(Icons.campaign, 'Alarm',
                              () => _player.play(AssetSource('alarm.wav'))),
                          _tool(Icons.volume_off, 'Sustur', () => _player.stop()),
                          _tool(Icons.face, 'Beni tanıt', _enrollOwner),
                        ]),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Mod'),
                        trailing: DropdownButton<String>(
                          value: _mode,
                          items: [
                            for (final m in _modes)
                              DropdownMenuItem(value: m, child: Text(m))
                          ],
                          onChanged: (m) {
                            if (m != null) _applyMode(m);
                          },
                        ),
                      ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Nöbet (hareket algılama)'),
                        value: _guardOn,
                        onChanged: (v) => setState(() {
                          _guardOn = v;
                          _grid = null;
                        }),
                      ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Karşılama modu (kapıda kuralları anlat)'),
                        value: _welcomeMode,
                        onChanged: (v) => setState(() => _welcomeMode = v),
                      ),
                      SwitchListTile(
                        dense: true,
                        title: Text(Ai.hasKey
                            ? "Yapay zeka (fotoğraflar Google Gemini'ye gider)"
                            : 'Yapay zeka kapalı (anahtar yok)'),
                        value: _aiOn && Ai.hasKey,
                        onChanged: Ai.hasKey ? (v) => setState(() => _aiOn = v) : null,
                      ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Sesli uyarı (kural ihlalinde)'),
                        value: _voiceOn,
                        onChanged: (v) => setState(() => _voiceOn = v),
                      ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('Çocuk günlüğü (yapay zeka notları)'),
                        value: _diaryOn,
                        onChanged: (v) => setState(() => _diaryOn = v),
                      ),
                      ListTile(
                        dense: true,
                        title: Text(
                            'Hassasiyet (eşik: ${_sensitivity.toStringAsFixed(0)})'),
                        subtitle: Slider(
                          min: 4,
                          max: 40,
                          value: _sensitivity,
                          onChanged: (v) => setState(() => _sensitivity = v),
                        ),
                      ),
                      for (final e in _events.take(3))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                          child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(e, style: const TextStyle(fontSize: 12))),
                        ),
                    ]),
                  ),
                ),
              ),
            ]),
    );
  }
}


// ---------------------------------------------------------- Kare dönüştürme
class _Fr {
  final Uint8List buf;
  final int w, h, stride;
  final bool single; // tek düzlem: NV21 (Y + VU birlikte)
  final int width, quality, rot;
  _Fr(this.buf, this.w, this.h, this.stride, this.single, this.width,
      this.quality, this.rot);
}

int _cl(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

/// Üst düzey işlev: Isolate.run içinde çalışabilir.
Uint8List? _encodeFr(_Fr f) {
  try {
    final w = f.w, h = f.h, stride = f.stride, buf = f.buf;
    final s = w ~/ f.width < 1 ? 1 : w ~/ f.width;
    final ow = w ~/ s, oh = h ~/ s;
    final vuBase = stride * h;
    final hasChroma = f.single && buf.length >= vuBase + stride * (h ~/ 2);
    final rgb = Uint8List(ow * oh * 3);
    var k = 0;
    for (var oy = 0; oy < oh; oy++) {
      final y = oy * s;
      final row = y * stride;
      final crow = vuBase + (y >> 1) * stride;
      for (var ox = 0; ox < ow; ox++) {
        final x = ox * s;
        final yy = buf[row + x];
        if (hasChroma) {
          final i = crow + (x & ~1);
          final v = buf[i] - 128;
          final u = buf[i + 1] - 128;
          rgb[k++] = _cl(yy + ((359 * v) >> 8));
          rgb[k++] = _cl(yy - ((88 * u + 183 * v) >> 8));
          rgb[k++] = _cl(yy + ((454 * u) >> 8));
        } else {
          rgb[k++] = yy;
          rgb[k++] = yy;
          rgb[k++] = yy;
        }
      }
    }
    var im = img.Image.fromBytes(
        width: ow, height: oh, bytes: rgb.buffer, numChannels: 3);
    if (f.rot != 0) im = img.copyRotate(im, angle: f.rot);
    return img.encodeJpg(im, quality: f.quality);
  } catch (_) {
    return null;
  }
}
