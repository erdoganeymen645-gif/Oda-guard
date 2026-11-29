import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;

/// İki telefon aynı "oda kodu" ile Firestore üzerinden konuşur:
/// rooms/{kod}/events    -> kamera telefonundan panele olaylar (fotoğraflı)
/// rooms/{kod}/commands  -> panelden kamera telefonuna komutlar
/// rooms/{kod}           -> canlı kare (liveFrame) ve canlı açık mı (live)
class Cloud {
  final String room;
  Cloud(this.room);

  DocumentReference<Map<String, dynamic>> get roomDoc =>
      FirebaseFirestore.instance.collection('rooms').doc(room);

  /// Fotoğrafı küçültüp base64 yapar (Storage yerine doğrudan Firestore'a girer).
  static String? compressJpg(Uint8List bytes,
      {int width = 640, int quality = 60}) {
    final d = img.decodeJpg(bytes);
    if (d == null) return null;
    final r = img.copyResize(d, width: width);
    return base64Encode(img.encodeJpg(r, quality: quality));
  }

  Future<void> sendEvent(String type, String text, {String? photoPath}) async {
    String? photo;
    if (photoPath != null) {
      photo = compressJpg(await File(photoPath).readAsBytes());
    }
    await roomDoc.collection('events').add({
      'type': type,
      'text': text,
      'photo': photo,
      'ts': FieldValue.serverTimestamp(),
    });
  }

  Future<void> sendEventB64(String type, String text, String photoB64) =>
      roomDoc.collection('events').add({
        'type': type,
        'text': text,
        'photo': photoB64,
        'ts': FieldValue.serverTimestamp(),
      });

  Stream<QuerySnapshot<Map<String, dynamic>>> events() => roomDoc
      .collection('events')
      .orderBy('ts', descending: true)
      .limit(30)
      .snapshots();

  Future<void> sendCommand(String type, {String text = ''}) =>
      roomDoc.collection('commands').add({
        'type': type,
        'text': text,
        'ts': FieldValue.serverTimestamp(),
      });

  /// Kamera telefonu dinler. İlk anlık görüntü (eski komutlar) atlanır.
  StreamSubscription listenCommands(
      void Function(String type, String text) onCommand) {
    var first = true;
    return roomDoc
        .collection('commands')
        .orderBy('ts', descending: true)
        .limit(5)
        .snapshots()
        .listen((snap) {
      if (first) {
        first = false;
        return;
      }
      for (final c in snap.docChanges) {
        if (c.type == DocumentChangeType.added) {
          final d = c.doc.data();
          if (d != null) onCommand(d['type'] ?? '', d['text'] ?? '');
        }
      }
    });
  }

  Future<void> saveToken(String token) => roomDoc
      .collection('tokens')
      .doc(token)
      .set({'ts': FieldValue.serverTimestamp()});

  Future<void> setLiveFrame(String base64Jpg) =>
      roomDoc.set({'liveFrame': base64Jpg}, SetOptions(merge: true));
}
