import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:noise_meter/noise_meter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import 'package:permission_handler/permission_handler.dart';

import 'cloud.dart';
import 'faces.dart';
import 'lock.dart';
import 'music.dart';
import 'panel.dart';
import 'welcome.dart';

late List<CameraDescription> cameras;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  cameras = await availableCameras();
  runApp(MaterialApp(
    title: 'Oda Guard',
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
    home: const LockGate(),
  ));
}

// ---------------------------------------------------------------- Rol seçimi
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
      appBar: AppBar(title: const Text('Oda Guard')),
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
  final List<String> _events = [];

  int _camIndex = 0;
  bool _torchOn = false;
  bool _guardOn = true;
  bool _welcomeMode = false; // açıkken algılamada alarm yerine karşılama çalışır
  bool _live = false; // panel canlı izlemeyi açtı mı
  bool _alarmEnabled = true;
  String _mode = 'Misafir';
  static const _modes = ['Misafir', 'Nöbetçi', 'Kırmızı alarm', 'Hayalet', 'Gözcü', 'Uyku'];
  DateTime? _heykelUntil;
  bool _heykelMoved = false;
  Uint8List? _baseline;
  void Function(CameraImage)? _snapAction; // bir sonraki kareyle çalışır
  YoutubePlayerController? _yt; // şarkı çalar (görünmez 1x1 oynatıcı)
  static const _gw = 8, _gh = 6; // hareket yoğunluk ızgarası
  StreamSubscription<NoiseReading>? _noiseSub;
  DateTime _lastNoise = DateTime.fromMillisecondsSinceEpoch(0);
  static const _noiseDb = 85.0; // bunun üstü "ani yüksek ses"
  final List<int> _heat = List.filled(48, 0);
  double _sensitivity = 12; // düşük = daha hassas
  Uint8List? _lastFrame;
  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastLive = DateTime.fromMillisecondsSinceEpoch(0);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _welcome.init();
    _cmdSub = _cloud.listenCommands(_onCommand);
    _init();
  }

  Future<void> _init() async {
    await [Permission.camera, Permission.microphone].request();
    await _controller?.dispose();
    final c = CameraController(
      cameras[_camIndex],
      ResolutionPreset.medium,
      enableAudio: false, // mikrofonu konuşma tanıma kullanıyor
      imageFormatGroup: ImageFormatGroup.nv21, // Android (ML Kit uyumlu)
    );
    await c.initialize();
    _controller = c;
    _lastFrame = null;
    await c.startImageStream(_onFrame);
    _startNoise();
    if (mounted) setState(() {});
  }

  // Panelden gelen komutlar
  void _onCommand(String type, String text) {
    switch (type) {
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
        break;
      case 'live_off':
        _live = false;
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
      case 'song':
        _playSong(text);
        break;
      case 'song_stop':
        _yt?.pause();
        break;
      case 'heatmap':
        _sendHeatmap();
        break;
    }
  }

  void _onFrame(CameraImage ci) {
    final now = DateTime.now();
    if (_busy || now.difference(_lastCheck).inMilliseconds < 300) return;
    _lastCheck = now;

    final snap = _snapAction;
    if (snap != null) {
      _snapAction = null;
      snap(ci);
    }

    // Canlı izleme: ~6 sn'de bir siyah-beyaz küçük kare (ntfy hız sınırı için)
    if (_live && now.difference(_lastLive).inSeconds >= 6) {
      _lastLive = now;
      _pushLive(ci);
    }
    final heykel = _heykelUntil != null && now.isBefore(_heykelUntil!);
    if (!_guardOn && !heykel) return;

    // Hareket algılama: kareler arası parlaklık farkı
    final y = ci.planes[0].bytes;
    final prev = _lastFrame;
    _lastFrame = Uint8List.fromList(y);
    if (prev == null || prev.length != y.length) return;

    var sum = 0, count = 0;
    final fw = ci.width, fh = ci.height;
    for (var i = 0; i < y.length; i += 50) {
      final d = (y[i] - prev[i]).abs();
      sum += d;
      count++;
      if (d > 25) {
        final row = i ~/ fw, col = i % fw;
        if (row < fh) _heat[(row * _gh ~/ fh) * _gw + (col * _gw ~/ fw)]++;
      }
    }
    final avg = sum / count;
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

  void _pushLive(CameraImage ci) {
    try {
      final w = ci.width, h = ci.height;
      final gray = _grayOf(ci);
      var im = img.Image.fromBytes(
          width: w, height: h, bytes: gray.buffer, numChannels: 1);
      final rot = _controller!.description.sensorOrientation;
      if (rot != 0) im = img.copyRotate(im, angle: rot);
      im = img.copyResize(im, width: 320);
      _cloud.setLiveFrame(base64Encode(img.encodeJpg(im, quality: 50)));
    } catch (_) {}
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

      if (_welcomeMode) {
        // Soruları sorarken birkaç kare çek, en iyi portreyi seç
        final shots = <String>[path];
        final r = await _welcome.run(snap: () async {
          try {
            final f = await c.takePicture();
            shots.add(f.path);
          } catch (_) {}
        });
        final best = await Faces.pickBest(shots);
        final text = '${r.summary}  •  ${best.faces} yüz görüldü';
        setState(() => _events.insert(0, text));
        await _cloud.sendEvent('karşılama', text, photoPath: best.path);
        _cloud.notify('Karşılama tamamlandı, ayrıntı panelde.');
        await _welcome.offerStory(r);
        await _welcome.offerSong(_playSong);
      } else {
        final text = 'Hareket algılandı (skor ${score.toStringAsFixed(1)})';
        setState(() => _events.insert(0, '$t  $text'));
        await _cloud.sendEvent('hareket', text, photoPath: path);
      }
    } catch (e) {
      if (mounted) setState(() => _events.insert(0, 'Hata: $e'));
    } finally {
      _lastFrame = null;
      await c.startImageStream(_onFrame);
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
      _lastFrame = null;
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

  Future<void> _playSong(String query) async {
    if (!Music.hasKey) {
      await _welcome.say('Şarkı için YouTube anahtarı eksik.');
      return;
    }
    final r = await Music.search(query);
    if (r == null) {
      await _welcome.say('Bu şarkıyı bulamadım.');
      return;
    }
    await _welcome.say('Tamam, çalıyorum.');
    if (!mounted) return;
    setState(() {
      if (_yt == null) {
        _yt = YoutubePlayerController(
          initialVideoId: r.id,
          flags: const YoutubePlayerFlags(autoPlay: true, hideControls: true),
        );
      } else {
        _yt!.load(r.id);
      }
    });
    _cloud.sendEvent('şarkı', 'Çalıyor: ${r.title}');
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

  Future<void> _toggleTorch() async {
    _torchOn = !_torchOn;
    await _controller?.setFlashMode(_torchOn ? FlashMode.torch : FlashMode.off);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cmdSub?.stop();
    _yt?.dispose();
    _noiseSub?.cancel();
    _controller?.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: Text('Kamera  •  ${widget.room}')),
      body: c == null || !c.value.isInitialized
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              AspectRatio(
                  aspectRatio: c.value.aspectRatio, child: CameraPreview(c)),
              if (_yt != null)
                SizedBox(width: 1, height: 1, child: YoutubePlayer(controller: _yt!)),
              Wrap(spacing: 8, children: [
                IconButton(
                  tooltip: 'Fener',
                  icon: Icon(
                      _torchOn ? Icons.flashlight_on : Icons.flashlight_off),
                  onPressed: _toggleTorch,
                ),
                IconButton(
                  tooltip: 'Kamera çevir',
                  icon: const Icon(Icons.cameraswitch),
                  onPressed: () {
                    _camIndex = (_camIndex + 1) % cameras.length;
                    _init();
                  },
                ),
                IconButton(
                  tooltip: 'Alarmı dene',
                  icon: const Icon(Icons.campaign),
                  onPressed: () => _player.play(AssetSource('alarm.wav')),
                ),
                IconButton(
                  tooltip: 'Alarmı sustur',
                  icon: const Icon(Icons.volume_off),
                  onPressed: () => _player.stop(),
                ),
              ]),
              ListTile(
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
                title: const Text('Nöbet (hareket algılama)'),
                value: _guardOn,
                onChanged: (v) => setState(() {
                  _guardOn = v;
                  _lastFrame = null;
                }),
              ),
              SwitchListTile(
                title: const Text('Karşılama modu (kapıda kuralları anlat)'),
                value: _welcomeMode,
                onChanged: (v) => setState(() => _welcomeMode = v),
              ),
              ListTile(
                title: Text(
                    'Hassasiyet (eşik: ${_sensitivity.toStringAsFixed(0)})'),
                subtitle: Slider(
                  min: 4,
                  max: 40,
                  value: _sensitivity,
                  onChanged: (v) => setState(() => _sensitivity = v),
                ),
              ),
              Expanded(
                child: ListView(
                  children: [for (final e in _events) ListTile(title: Text(e))],
                ),
              ),
            ]),
    );
  }
}
