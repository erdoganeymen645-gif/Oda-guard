import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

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
  final List<_Ev> _events = [];
  String? _liveUrl;
  bool _live = false;
  final _stt = SpeechToText();
  bool _sttReady = false;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    // Son ~12 saatin geçmişini yükler, sonra yeni olayları canlı dinler
    _evSub = _cloud.listenEvents(_onEvent, sinceSec: _startSec - 12 * 3600);
  }

  @override
  void dispose() {
    if (_live) _cloud.sendCommand('live_off');
    _evSub?.stop();
    _liveSub?.stop();
    _stt.stop();
    _text.dispose();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> m) {
    final meta = Cloud.decodeMeta(m);
    if (meta == null) return;
    final t = (m['time'] is int) ? m['time'] as int : 0;
    final att = m['attachment'];
    final photo = att is Map ? att['url'] as String? : null;
    final ev = _Ev('${meta['t'] ?? ''}', '${meta['x'] ?? ''}',
        DateTime.fromMillisecondsSinceEpoch(t * 1000), photo);
    if (!mounted) return;
    setState(() {
      _events.add(ev);
      _events.sort((a, b) => b.ts.compareTo(a.ts));
      if (_events.length > 100) _events.removeRange(100, _events.length);
    });
    // Panel açıkken yeni olayda titreşim + sistem sesi (geçmiş yüklenirken değil)
    if (t >= _startSec) {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    }
  }

  void _toggleLive() {
    setState(() => _live = !_live);
    _cloud.sendCommand(_live ? 'live_on' : 'live_off');
    if (_live) {
      _liveSub = _cloud.listenLive((m) {
        final att = m['attachment'];
        final u = att is Map ? att['url'] as String? : null;
        if (u != null && mounted) setState(() => _liveUrl = u);
      });
    } else {
      _liveSub?.stop();
      _liveSub = null;
      setState(() => _liveUrl = null);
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
    _cloud.sendCommand('say', text: t);
    _text.clear();
  }

  void _summary() {
    final byType = <String, int>{};
    final hours = <int, int>{};
    for (final e in _events) {
      byType[e.type] = (byType[e.type] ?? 0) + 1;
      if (e.type == 'hareket') {
        hours[e.ts.hour] = (hours[e.ts.hour] ?? 0) + 1;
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
        title: const Text('Son olaylar (en fazla 12 saat)'),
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
            decoration: const InputDecoration(hintText: 'Şarkı veya sanatçı adı')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Çal')),
        ],
      ),
    );
    if (q != null && q.isNotEmpty) _cloud.sendCommand('song', text: q);
  }

  Widget _thumb(String url) => Image.network(url,
      width: 56,
      height: 56,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Panel  •  ${widget.room}')),
      body: Column(children: [
        Wrap(spacing: 4, children: [
          IconButton(
              tooltip: 'Fener aç/kapa',
              icon: const Icon(Icons.flashlight_on),
              onPressed: () => _cloud.sendCommand('torch')),
          IconButton(
              tooltip: 'Alarm çal',
              icon: const Icon(Icons.campaign),
              onPressed: () => _cloud.sendCommand('alarm')),
          IconButton(
              tooltip: 'Alarmı sustur',
              icon: const Icon(Icons.volume_off),
              onPressed: () => _cloud.sendCommand('alarm_stop')),
          IconButton(
              tooltip: 'Canlı izle',
              icon: Icon(_live ? Icons.stop_circle : Icons.videocam),
              onPressed: _toggleLive),
          IconButton(
              tooltip: 'Telefon bildirimi nasıl alınır',
              icon: const Icon(Icons.notifications_active),
              onPressed: () => showDialog(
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
        Wrap(spacing: 4, children: [
          PopupMenuButton<String>(
            tooltip: 'Mod seç',
            icon: const Icon(Icons.tune),
            onSelected: (m) => _cloud.sendCommand('mode', text: m),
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
              onPressed: () => _cloud.sendCommand('game_heykel')),
          IconButton(
              tooltip: 'Yalan makinesi (oyun)',
              icon: const Icon(Icons.psychology),
              onPressed: () => _cloud.sendCommand('game_yalan')),
          IconButton(
              tooltip: 'Önce fotoğrafını kaydet',
              icon: const Icon(Icons.photo_camera_back),
              onPressed: () => _cloud.sendCommand('baseline')),
          IconButton(
              tooltip: 'Sonra: farkı göster',
              icon: const Icon(Icons.compare),
              onPressed: () => _cloud.sendCommand('compare')),
          IconButton(
              tooltip: 'Şarkı aç (YouTube)',
              icon: const Icon(Icons.music_note),
              onPressed: _askSong),
          IconButton(
              tooltip: 'Şarkıyı durdur',
              icon: const Icon(Icons.pause_circle),
              onPressed: () => _cloud.sendCommand('song_stop')),
          IconButton(
              tooltip: 'Hareket ısı haritası',
              icon: const Icon(Icons.grid_on),
              onPressed: () => _cloud.sendCommand('heatmap')),
          IconButton(
              tooltip: 'Olay özeti',
              icon: const Icon(Icons.summarize),
              onPressed: _summary),
        ]),
        if (_live)
          _liveUrl == null
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Canlı kare bekleniyor...'))
              : Image.network(_liveUrl!, height: 220, gaplessPlayback: true),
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
            IconButton(
                tooltip: 'Konuş, yazıya çevirip okutsun',
                icon: Icon(_listening ? Icons.mic : Icons.mic_none,
                    color: _listening ? Colors.red : null),
                onPressed: _mic),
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
                    final e = _events[i];
                    final photo = e.photo;
                    return ListTile(
                      leading: photo == null
                          ? const Icon(Icons.notifications)
                          : GestureDetector(
                              onTap: () => showDialog(
                                  context: context,
                                  builder: (_) =>
                                      Dialog(child: Image.network(photo))),
                              child: _thumb(photo),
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
    );
  }
}
