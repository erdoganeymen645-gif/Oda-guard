import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cloud.dart';

class PanelScreen extends StatefulWidget {
  final String room;
  final String host; // kamera telefonunun IP adresi
  const PanelScreen({super.key, required this.room, required this.host});

  @override
  State<PanelScreen> createState() => _PanelScreenState();
}

class _PanelScreenState extends State<PanelScreen> {
  late final PanelClient _c = PanelClient(widget.host, widget.room);
  final _text = TextEditingController();
  final List<Map<String, dynamic>> _events = []; // en yeni başta
  int _lastId = 0;
  bool _first = true, _live = false, _polling = false;
  String? _liveB64;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    _poll();
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_live) _cmd('live_off');
    _text.dispose();
    super.dispose();
  }

  void _cmd(String type, {String text = ''}) {
    _c.sendCommand(type, text: text).catchError((_) {});
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final fresh = await _c.events(_lastId);
      final frame = _live ? await _c.live() : null;
      if (!mounted) return;
      setState(() {
        _error = null;
        if (fresh.isNotEmpty) {
          _events.insertAll(0, fresh);
          _lastId = fresh.first['id'] as int;
        }
        if (frame != null) _liveB64 = frame;
      });
      if (fresh.isNotEmpty && !_first) {
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
      }
      _first = false;
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Kameraya bağlanılamıyor. IP adresi, oda kodu ve Wi-Fi aynı mı?');
      }
    } finally {
      _polling = false;
    }
  }

  void _toggleLive() {
    setState(() => _live = !_live);
    _cmd(_live ? 'live_on' : 'live_off');
  }

  void _say() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _cmd('say', text: t);
    _text.clear();
  }

  void _summary() {
    final since =
        DateTime.now().subtract(const Duration(hours: 24)).millisecondsSinceEpoch;
    final byType = <String, int>{};
    final hours = <int, int>{};
    for (final e in _events) {
      final ts = e['ts'] as int;
      if (ts < since) continue;
      final t = e['type'] as String? ?? '?';
      byType[t] = (byType[t] ?? 0) + 1;
      if (t == 'hareket') {
        final h = DateTime.fromMillisecondsSinceEpoch(ts).hour;
        hours[h] = (hours[h] ?? 0) + 1;
      }
    }
    final lines = byType.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    final peak = hours.isEmpty
        ? ''
        : '\nEn yoğun hareket saati: '
            '${hours.entries.reduce((a, b) => a.value >= b.value ? a : b).key}:00';
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Son 24 saat'),
        content: Text(lines.isEmpty ? 'Olay yok' : '$lines$peak'),
      ),
    );
  }

  Future<void> _askSong() async {
    final c = TextEditingController();
    final q = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hangi şarkı?'),
        content: TextField(
            controller: c,
            autofocus: true,
            decoration:
                const InputDecoration(hintText: 'Şarkı veya sanatçı adı')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Çal')),
        ],
      ),
    );
    if (q != null && q.isNotEmpty) _cmd('song', text: q);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Panel  •  ${widget.host}')),
      body: Column(children: [
        if (_error != null)
          Container(
            width: double.infinity,
            color: Colors.red.shade100,
            padding: const EdgeInsets.all(8),
            child: Text(_error!),
          ),
        Wrap(spacing: 4, children: [
          IconButton(
              tooltip: 'Fener aç/kapa',
              icon: const Icon(Icons.flashlight_on),
              onPressed: () => _cmd('torch')),
          IconButton(
              tooltip: 'Alarm çal',
              icon: const Icon(Icons.campaign),
              onPressed: () => _cmd('alarm')),
          IconButton(
              tooltip: 'Alarmı sustur',
              icon: const Icon(Icons.volume_off),
              onPressed: () => _cmd('alarm_stop')),
          IconButton(
              tooltip: 'Canlı izle',
              icon: Icon(_live ? Icons.stop_circle : Icons.videocam),
              onPressed: _toggleLive),
        ]),
        Wrap(spacing: 4, children: [
          PopupMenuButton<String>(
            tooltip: 'Mod seç',
            icon: const Icon(Icons.tune),
            onSelected: (m) => _cmd('mode', text: m),
            itemBuilder: (_) => [
              for (final m in [
                'Misafir', 'Nöbetçi', 'Kırmızı alarm', 'Hayalet', 'Gözcü', 'Uyku'
              ])
                PopupMenuItem(value: m, child: Text(m))
            ],
          ),
          IconButton(
              tooltip: 'Heykel oyunu',
              icon: const Icon(Icons.accessibility_new),
              onPressed: () => _cmd('game_heykel')),
          IconButton(
              tooltip: 'Yalan makinesi (oyun)',
              icon: const Icon(Icons.psychology),
              onPressed: () => _cmd('game_yalan')),
          IconButton(
              tooltip: 'Önce fotoğrafını kaydet',
              icon: const Icon(Icons.photo_camera_back),
              onPressed: () => _cmd('baseline')),
          IconButton(
              tooltip: 'Sonra: farkı göster',
              icon: const Icon(Icons.compare),
              onPressed: () => _cmd('compare')),
          IconButton(
              tooltip: 'Şarkı aç (YouTube)',
              icon: const Icon(Icons.music_note),
              onPressed: _askSong),
          IconButton(
              tooltip: 'Şarkıyı durdur',
              icon: const Icon(Icons.pause_circle),
              onPressed: () => _cmd('song_stop')),
          IconButton(
              tooltip: 'Hareket ısı haritası',
              icon: const Icon(Icons.grid_on),
              onPressed: () => _cmd('heatmap')),
          IconButton(
              tooltip: 'Son 24 saat özeti',
              icon: const Icon(Icons.summarize),
              onPressed: _summary),
          IconButton(
              tooltip: 'Yapay zeka çocukla sohbet etsin',
              icon: const Icon(Icons.chat),
              onPressed: () => _cmd('chat')),
        ]),
        if (_live)
          _liveB64 == null
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Canlı kare bekleniyor...'))
              : Image.memory(base64Decode(_liveB64!),
                  height: 220, gaplessPlayback: true),
        Wrap(spacing: 6, children: [
          for (final m in [
            'Orada dur!', 'Geliyorum!', 'Eşyalara dokunma.', 'Seni görüyorum!'
          ])
            ActionChip(label: Text(m), onPressed: () => _cmd('say', text: m)),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _text,
                decoration: const InputDecoration(
                    hintText: 'Çocuğa söylenecek mesaj (telefon sesli okur)'),
                onSubmitted: (_) => _say(),
              ),
            ),
            IconButton(icon: const Icon(Icons.send), onPressed: _say),
          ]),
        ),
        const Divider(),
        Expanded(
          child: _events.isEmpty
              ? const Center(child: Text('Henüz olay yok'))
              : ListView.builder(
                  itemCount: _events.length,
                  itemBuilder: (context, i) {
                    final d = _events[i];
                    final ts = DateTime.fromMillisecondsSinceEpoch(d['ts'] as int);
                    final photo = d['photo'] as String?;
                    return ListTile(
                      leading: photo == null
                          ? const Icon(Icons.notifications)
                          : GestureDetector(
                              onTap: () => showDialog(
                                  context: context,
                                  builder: (_) => Dialog(
                                      child: Image.memory(base64Decode(photo)))),
                              child: Image.memory(base64Decode(photo),
                                  width: 56, height: 56, fit: BoxFit.cover),
                            ),
                      title: Text(d['text'] ?? ''),
                      subtitle: Text('${ts.hour.toString().padLeft(2, '0')}:'
                          '${ts.minute.toString().padLeft(2, '0')}  •  ${d['type']}'),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
