import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart';

import 'ai.dart';
import 'cloud.dart';

class _Ev {
  final String type;
  final String text;
  final DateTime ts;
  final String? photo;
  _Ev(this.type, this.text, this.ts, this.photo);
}

class PanelScreen extends StatefulWidget {
  final String room;
  const PanelScreen({super.key, required this.room});

  @override
  State<PanelScreen> createState() => _PanelScreenState();
}

class _PanelScreenState extends State<PanelScreen> {
  late final Cloud _cloud = Cloud(widget.room);
  final _text = TextEditingController();
  final int _startSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  NtfyStream? _evSub;
  NtfyStream? _liveSub;
  Timer? _tick;
  final List<_Ev> _events = [];
  DateTime? _lastBeat; // kamera telefonundan son "buradayım" sinyali
  String? _liveUrl; // internetten gelen yavaş kare
  String? _lanUrl; // kamera telefonunun adres(ler)i, virgülle ayrılmış
  int _lanIdx = 0; // sıradaki denenecek adres
  Uint8List? _lanBytes; // yerel ağdan gelen akıcı kare
  DateTime? _lanAt;
  bool _polling = false;
  bool _live = false;
  final _stt = SpeechToText();
  bool _sttReady = false;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    // Son ~3 saatin geçmişini yükler, sonra yeni olayları canlı dinler
    _evSub = _cloud.listenEvents(_onEvent, sinceSec: _startSec - 12 * 3600);
    unawaited(_cloud.sendCommand('ping'));
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    if (_live) _cloud.sendCommand('live_off');
    _live = false;
    _evSub?.stop();
    _liveSub?.stop();
    _tick?.cancel();
    _stt.stop();
    _text.dispose();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> m) {
    final meta = Cloud.decodeMeta(m);
    if (meta == null) return;
    final type = '${meta['t'] ?? ''}';
    final text = '${meta['x'] ?? ''}';
    final t = (m['time'] is int) ? m['time'] as int : 0;
    final when = DateTime.fromMillisecondsSinceEpoch(t * 1000);
    if (type == 'nabiz') {
      if (mounted) setState(() => _lastBeat = when);
      return;
    }
    if (type == 'ip') {
      _lanUrl = text;
      if (_live) _pollLan();
      return;
    }
    final att = m['attachment'];
    final photo = att is Map ? att['url'] as String? : null;
    if (!mounted) return;
    setState(() {
      _events.add(_Ev(type, text, when, photo));
      _events.sort((a, b) => b.ts.compareTo(a.ts));
      if (_events.length > 400) _events.removeRange(400, _events.length);
    });
    // Panel açıkken yeni olayda titreşim + sistem sesi (geçmiş yüklenirken değil)
    if (t >= _startSec) {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    }
  }

  void _cmd(String type, {String text = '', String? label}) {
    unawaited(_cloud.sendCommand(type, text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          duration: const Duration(milliseconds: 900),
          content: Text('${label ?? type} gönderildi')));
  }

  void _toggleLive() {
    setState(() => _live = !_live);
    _cmd(_live ? 'live_on' : 'live_off', label: _live ? 'Canlı izle' : 'Canlı kapat');
    if (_live) unawaited(_cloud.sendCommand('ping'));
    if (_live) {
      _liveSub = _cloud.listenLive((m) {
        final att = m['attachment'];
        final u = att is Map ? att['url'] as String? : null;
        if (u != null && mounted) setState(() => _liveUrl = u);
      });
      _pollLan();
    } else {
      _liveSub?.stop();
      _liveSub = null;
      setState(() {
        _liveUrl = null;
        _lanBytes = null;
      });
    }
  }

  static int _indexOf(Uint8List b, List<int> pat) {
    for (var i = 0; i + pat.length <= b.length; i++) {
      var ok = true;
      for (var j = 0; j < pat.length; j++) {
        if (b[i + j] != pat[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    return -1;
  }

  // Aynı Wi-Fi'deyken kamera telefonundan kesintisiz MJPEG akışı okur
  Future<void> _pollLan() async {
    if (_polling) return;
    _polling = true;
    var fails = 0;
    try {
      while (_live && mounted) {
        final all = _lanUrl?.split(',').where((u) => u.isNotEmpty).toList();
        final url = (all == null || all.isEmpty) ? null : all[_lanIdx % all.length];
        if (url == null) {
          await Future.delayed(const Duration(seconds: 1));
          continue;
        }
        final client = http.Client();
        try {
          final res = await client
              .send(http.Request('GET', Uri.parse('$url/stream')))
              .timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            fails = 0;
            var acc = Uint8List(0);
            await for (final chunk
                in res.stream.timeout(const Duration(seconds: 5))) {
              if (!_live || !mounted) break;
              final n = Uint8List(acc.length + chunk.length)
                ..setRange(0, acc.length, acc)
                ..setRange(acc.length, acc.length + chunk.length, chunk);
              acc = n;
              while (true) {
                final h = _indexOf(acc, const [13, 10, 13, 10]);
                if (h < 0) break;
                final head = latin1.decode(acc.sublist(0, h), allowInvalid: true);
                final m = RegExp(r'Content-Length:\s*(\d+)', caseSensitive: false)
                    .firstMatch(head);
                if (m == null) {
                  acc = acc.sublist(h + 4);
                  continue;
                }
                final len = int.parse(m.group(1)!);
                final start = h + 4;
                if (acc.length < start + len) break;
                final frame = Uint8List.fromList(acc.sublist(start, start + len));
                acc = acc.sublist(start + len);
                if (mounted) {
                  setState(() {
                    _lanBytes = frame;
                    _lanAt = DateTime.now();
                  });
                }
              }
            }
          }
        } catch (_) {
          fails++;
          _lanIdx++; // bu adres çalışmadı, sıradakini dene
        } finally {
          client.close();
        }
        if (_live && mounted) {
          await Future.delayed(Duration(milliseconds: fails > 3 ? 2000 : 500));
        }
      }
    } finally {
      _polling = false;
    }
  }

  // Mikrofon: konuşunca yazıya çevirir, kamera telefonuna sesli okutur
  Future<void> _mic() async {
    if (_listening) {
      await _stt.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!_sttReady) {
      _sttReady = await _stt.initialize(onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) {
          setState(() => _listening = false);
        }
      });
    }
    if (!_sttReady) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Mikrofon veya ses tanıma açılamadı (izin ver).')));
      }
      return;
    }
    setState(() => _listening = true);
    await _stt.listen(
      localeId: 'tr_TR',
      listenFor: const Duration(seconds: 15),
      onResult: (r) {
        _text.text = r.recognizedWords;
        if (r.finalResult) {
          if (mounted) setState(() => _listening = false);
          _say();
        }
      },
    );
  }

  void _say() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _cmd('say', text: t, label: 'Mesaj');
    _text.clear();
  }

  // Odaya sor: yazdığın soruyu kamera telefonu kare çekip yapay zekaya sorar
  void _ask() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _cmd('ask', text: t, label: 'Soru');
    _text.clear();
  }

  String _hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  void _showDiary() {
    final d = _events.where((e) => e.type == 'günlük').toList()
      ..sort((a, b) => a.ts.compareTo(b.ts));
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Çocuk günlüğü'),
        content: SizedBox(
          width: double.maxFinite,
          child: d.isEmpty
              ? const Text('Henüz not yok. Çocuk odadayken yaklaşık 30 saniyede bir not düşer.')
              : ListView(shrinkWrap: true, children: [
                  for (final e in d)
                    ListTile(
                      dense: true,
                      leading: Text(_hm(e.ts)),
                      title: Text(e.text),
                    ),
                ]),
        ),
      ),
    );
  }

  Future<String> _buildSummary() async {
    if (!Ai.hasKey) return 'Yapay zeka anahtarı yok, özet çıkarılamadı.';
    final ev = _events.toList()..sort((a, b) => a.ts.compareTo(b.ts));
    if (ev.isEmpty) return 'Henüz kayıt yok.';
    final recent = ev.length > 150 ? ev.sublist(ev.length - 150) : ev;
    final lines = recent
        .map((e) => '${_hm(e.ts)} [${e.type}] ${e.text.replaceAll("\n", " ")}')
        .join('\n');
    final r = await Ai.chat(
        'Aşağıda bir ev odasındaki kamera/alarm sisteminin olay kayıtları var '
        '(saat, tür, açıklama). Oda sahibi için Türkçe, 3-4 cümlelik düz yazı bir özet '
        'çıkar: kaç çocuk geldi (karşılama kayıtlarına bak), ne yaptılar, kaç uyarı çıktı, '
        'dikkat çeken bir şey var mı. Kayıtlarda olmayan hiçbir şeyi uydurma, suçlama yapma, '
        'madde işareti kullanma. Kayıtlar:\n$lines');
    return r ?? 'Özet alınamadı (günlük yapay zeka sınırı dolmuş olabilir).';
  }

  void _aiSummary() {
    final f = _buildSummary();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Yapay zeka özeti'),
        content: FutureBuilder<String>(
          future: f,
          builder: (c, snap) => snap.hasData
              ? SingleChildScrollView(child: SelectableText(snap.data!))
              : const SizedBox(
                  height: 60, child: Center(child: CircularProgressIndicator())),
        ),
      ),
    );
  }

  void _summary() {
    final byType = <String, int>{};
    final hours = <int, int>{};
    for (final e in _events) {
      byType[e.type] = (byType[e.type] ?? 0) + 1;
      if (e.type == 'hareket' || e.type == 'karşılama') {
        hours[e.ts.hour] = (hours[e.ts.hour] ?? 0) + 1;
      }
    }
    final lines = byType.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    final peak = hours.isEmpty
        ? ''
        : '\nEn yoğun saat: '
            '${hours.entries.reduce((a, b) => a.value >= b.value ? a : b).key}:00';
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Son olaylar (en fazla 12 saat)'),
        content: Text(lines.isEmpty ? 'Olay yok' : '$lines$peak'),
      ),
    );
  }

  Widget _look(IconData icon, String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon),
          Text(label, style: const TextStyle(fontSize: 11)),
        ]),
      );

  Widget _tool(IconData icon, String label, VoidCallback onTap) =>
      InkWell(onTap: onTap, child: _look(icon, label));

  Widget _liveBox() {
    final fresh = _lanBytes != null &&
        _lanAt != null &&
        DateTime.now().difference(_lanAt!).inSeconds < 3;
    Widget child;
    String tag;
    if (fresh) {
      child = Image.memory(_lanBytes!, gaplessPlayback: true, fit: BoxFit.contain);
      tag = 'Yerel ağ (canlı akış)';
    } else if (_liveUrl != null) {
      child = Image.network(_liveUrl!, gaplessPlayback: true, fit: BoxFit.contain);
      tag = 'İnternet (yavaş, ~6 sn)';
    } else {
      child = const Text('Canlı kare bekleniyor...',
          style: TextStyle(color: Colors.white70));
      tag = '';
    }
    return Container(
      color: Colors.black,
      width: double.infinity,
      height: MediaQuery.of(context).size.height * 0.42,
      child: Stack(alignment: Alignment.center, children: [
        child,
        if (tag.isNotEmpty)
          Positioned(
              top: 6,
              left: 8,
              child: Text(tag, style: const TextStyle(color: Colors.white70, fontSize: 11))),
      ]),
    );
  }

  List<_Ev> get _shown => _events.where((e) => e.type != 'günlük').toList();

  @override
  Widget build(BuildContext context) {
    final beatOk =
        _lastBeat != null && DateTime.now().difference(_lastBeat!).inMinutes < 12;
    return Scaffold(
      appBar: AppBar(
        title: Text('Panel  •  ${widget.room}', style: const TextStyle(fontSize: 16)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(children: [
              Icon(Icons.circle, size: 12, color: beatOk ? Colors.green : Colors.red),
              const SizedBox(width: 4),
              Text(ntfyError != null ? 'Bağlantı: $ntfyError' : (beatOk ? 'Kamera bağlı' : 'Kamera yok'),
                  style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ],
      ),
      body: Column(children: [
        if (_live) _liveBox(),
        Expanded(
          child: _shown.isEmpty
              ? const Center(child: Text('Henüz olay yok'))
              : ListView.builder(
                  itemCount: _shown.length,
                  itemBuilder: (context, i) {
                    final e = _shown[i];
                    final photo = e.photo;
                    final alert = e.type == 'uyarı';
                    return ListTile(
                      leading: photo == null
                          ? Icon(alert ? Icons.warning_amber : Icons.notifications,
                              color: alert ? Colors.red : null)
                          : GestureDetector(
                              onTap: () => showDialog(
                                  context: context,
                                  builder: (_) =>
                                      Dialog(child: Image.network(photo))),
                              child: Image.network(photo,
                                  width: 56,
                                  height: 56,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      const Icon(Icons.image_not_supported)),
                            ),
                      title: Text(e.text),
                      subtitle: Text(
                          '${e.ts.hour.toString().padLeft(2, '0')}:'
                          '${e.ts.minute.toString().padLeft(2, '0')}  •  ${e.type}'),
                    );
                  },
                ),
        ),
      ]),
      // Tuşlar altta
      bottomNavigationBar: Material(
        elevation: 8,
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    decoration: const InputDecoration(
                        hintText: 'Mesaj (▶ çocuğa okutur)  veya soru (? yapay zekaya sorar)'),
                    onSubmitted: (_) => _say(),
                  ),
                ),
                IconButton(
                    tooltip: 'Konuş, yazıya çevirip okutsun',
                    icon: Icon(_listening ? Icons.mic : Icons.mic_none,
                        color: _listening ? Colors.red : null),
                    onPressed: _mic),
                IconButton(
                    tooltip: 'Odaya sor (yapay zeka kare çekip cevaplar)',
                    icon: const Icon(Icons.help_outline),
                    onPressed: _ask),
                IconButton(icon: const Icon(Icons.send), onPressed: _say),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _tool(Icons.flashlight_on, 'Fener', () => _cmd('torch', label: 'Fener')),
                _tool(Icons.campaign, 'Alarm', () => _cmd('alarm', label: 'Alarm')),
                _tool(Icons.volume_off, 'Sustur',
                    () => _cmd('alarm_stop', label: 'Sustur')),
                _tool(_live ? Icons.stop_circle : Icons.videocam, 'Canlı', _toggleLive),
                _tool(Icons.zoom_in, 'Yakın', () => _cmd('zoom_in', label: 'Yakınlaştır')),
                _tool(Icons.zoom_out, 'Uzak', () => _cmd('zoom_out', label: 'Uzaklaştır')),
                PopupMenuButton<String>(
                  tooltip: 'Mod seç',
                  onSelected: (m) => _cmd('mode', text: m, label: 'Mod: $m'),
                  itemBuilder: (_) => [
                    for (final m in [
                      'Misafir', 'Nöbetçi', 'Kırmızı alarm', 'Hayalet', 'Gözcü', 'Uyku'
                    ])
                      PopupMenuItem(value: m, child: Text(m))
                  ],
                  child: _look(Icons.tune, 'Mod'),
                ),
                _tool(Icons.face, 'Beni tanıt',
                    () => _cmd('enroll', label: 'Beni tanıt')),
                _tool(Icons.accessibility_new, 'Heykel',
                    () => _cmd('game_heykel', label: 'Heykel oyunu')),
                _tool(Icons.psychology, 'Yalan',
                    () => _cmd('game_yalan', label: 'Yalan makinesi')),
                _tool(Icons.photo_camera_back, 'Önce',
                    () => _cmd('baseline', label: 'Önce fotoğrafı')),
                _tool(Icons.compare, 'Fark', () => _cmd('compare', label: 'Fark')),
                _tool(Icons.grid_on, 'Isı', () => _cmd('heatmap', label: 'Isı haritası')),
                _tool(Icons.menu_book, 'Günlük', _showDiary),
                _tool(Icons.auto_awesome, 'AI özet', _aiSummary),
                _tool(Icons.extension, 'Bilmece',
                    () => _cmd('game_bilmece', label: 'Bilmece')),
                _tool(Icons.quiz, '20 Soru',
                    () => _cmd('game_20soru', label: 'Yirmi soru')),
                _tool(Icons.casino, 'Sayı',
                    () => _cmd('game_sayi', label: 'Sayı tahmini')),
                _tool(Icons.summarize, 'Sayım', _summary),
                _tool(
                    Icons.notifications_active,
                    'Bildirim',
                    () => showDialog(
                        context: context,
                        builder: (_) => AlertDialog(
                              title: const Text('Bildirim kurulumu'),
                              content: SelectableText(
                                  'Bu telefonda ücretsiz "ntfy" uygulamasını kur, '
                                  '"+" ile konuya abone ol ve şu adı yaz:\n\n'
                                  '${_cloud.ntfyTopic}\n\n'
                                  'Uygulama kapalıyken de odaya biri girince bildirim gelir.'),
                            ))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
