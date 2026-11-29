import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'cloud.dart';

class PanelScreen extends StatefulWidget {
  final String room;
  const PanelScreen({super.key, required this.room});

  @override
  State<PanelScreen> createState() => _PanelScreenState();
}

class _PanelScreenState extends State<PanelScreen> {
  late final Cloud _cloud = Cloud(widget.room);
  final _text = TextEditingController();
  StreamSubscription? _alertSub;
  bool _live = false;

  @override
  void initState() {
    super.initState();
    _initPush();
    // Yeni olay gelince titreşim + sistem sesi (uygulama açıkken)
    var first = true;
    _alertSub = _cloud.events().listen((snap) {
      if (first) {
        first = false;
        return;
      }
      if (snap.docChanges.any((c) => c.type == DocumentChangeType.added)) {
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
      }
    });
  }

  @override
  void dispose() {
    if (_live) _cloud.sendCommand('live_off');
    _alertSub?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _toggleLive() {
    setState(() => _live = !_live);
    _cloud.sendCommand(_live ? 'live_on' : 'live_off');
  }

  void _say() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _cloud.sendCommand('say', text: t);
    _text.clear();
  }

  // Uygulama kapalıyken bildirim için bu telefonun jetonunu kaydet
  Future<void> _initPush() async {
    try {
      final m = FirebaseMessaging.instance;
      await m.requestPermission();
      final t = await m.getToken();
      if (t != null) await _cloud.saveToken(t);
      m.onTokenRefresh.listen(_cloud.saveToken);
    } catch (_) {}
  }

  Future<void> _summary() async {
    final since = Timestamp.fromDate(
        DateTime.now().subtract(const Duration(hours: 24)));
    final snap = await _cloud.roomDoc
        .collection('events')
        .where('ts', isGreaterThan: since)
        .get();
    final byType = <String, int>{};
    final hours = <int, int>{};
    for (final d in snap.docs) {
      final data = d.data();
      final t = data['type'] as String? ?? '?';
      byType[t] = (byType[t] ?? 0) + 1;
      final ts = (data['ts'] as Timestamp?)?.toDate();
      if (t == 'hareket' && ts != null) {
        hours[ts.hour] = (hours[ts.hour] ?? 0) + 1;
      }
    }
    final lines = byType.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    final peak = hours.isEmpty
        ? ''
        : '\nEn yoğun hareket saati: '
            '${hours.entries.reduce((a, b) => a.value >= b.value ? a : b).key}:00';
    if (!mounted) return;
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
              tooltip: 'Son 24 saat özeti',
              icon: const Icon(Icons.summarize),
              onPressed: _summary),
        ]),
        if (_live)
          StreamBuilder(
            stream: _cloud.roomDoc.snapshots(),
            builder: (context, snap) {
              final b64 = snap.data?.data()?['liveFrame'] as String?;
              if (b64 == null) {
                return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Canlı kare bekleniyor...'));
              }
              return Image.memory(base64Decode(b64),
                  height: 220, gaplessPlayback: true);
            },
          ),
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
          child: StreamBuilder(
            stream: _cloud.events(),
            builder: (context, snap) {
              final docs = snap.data?.docs ?? [];
              if (docs.isEmpty) {
                return const Center(child: Text('Henüz olay yok'));
              }
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final d = docs[i].data();
                  final ts = (d['ts'] as dynamic)?.toDate();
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
                    isThreeLine: d['ai'] != null,
                    subtitle: Text(
                      (ts == null
                              ? ''
                              : '${ts.hour.toString().padLeft(2, '0')}:'
                                  '${ts.minute.toString().padLeft(2, '0')}  •  ${d['type']}') +
                          (d['ai'] != null ? '\n${d['ai']}' : ''),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
