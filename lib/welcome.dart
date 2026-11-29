import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

class ChildRecord {
  final String name;
  final int? age;
  final String parent;
  final DateTime time;
  ChildRecord(this.name, this.age, this.parent, this.time);

  String get summary =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}'
      '  ${name.isEmpty ? "(ad alınamadı)" : name}'
      ', ${age ?? "?"} yaş, anne/baba: ${parent.isEmpty ? "?" : parent}';
}

/// Karşılama: önce ad ve yaş sorulur, yaşa göre kurallar okunur,
/// sonra kimin çocuğu olduğu sorulur.
class Welcome {
  final _tts = FlutterTts();
  final _stt = SpeechToText();
  bool _ready = false;

  // Düzenlenebilir metinler (ileride ayarlardan değiştirilecek)
  String ruleTextSmall(String name) =>
      '$name, odama hoş geldin! Burada oyuncaklarla oynayabilirsin. '
      'Ama eşyalara dikkat edelim, tamam mı? Çekmecelere dokunmuyoruz. '
      'Bir şey lazım olursa bana söyle.';

  String ruleTextBig(String name) =>
      'Hoş geldin $name. Burası benim odam, kuralım kısa ve net. '
      'Eşyalara dokunmadan önce sorarsın, zarar vermezsin. '
      'Çekmece, dolap ve bilgisayar yasak. Bir şey lazımsa çekinmeden söylersin. '
      'Oda kameralı, her şey kayıtta. Sözünü tutarsan sorun yok, adam gibi vakit geçiririz. '
      'Bir şeye zarar verirsen sorumluluğu sen alırsın, ben karışmam.';

  Future<void> init() async {
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.45);
    await _tts.awaitSpeakCompletion(true);
    _ready = await _stt.initialize();
  }

  // Konuşmalar sıraya girer, üst üste binmez
  Future<void> _chain = Future<void>.value();
  Future<void> say(String text) {
    _chain = _chain.then<void>((_) async {
      await _tts.speak(text);
    }).catchError((_) {});
    return _chain;
  }

  Future<String> _listen({int seconds = 6}) async {
    if (!_ready) return '';
    final done = Completer<String>();
    await _stt.listen(
      localeId: 'tr_TR',
      listenFor: Duration(seconds: seconds),
      onResult: (r) {
        if (r.finalResult && !done.isCompleted) done.complete(r.recognizedWords);
      },
    );
    return done.future
        .timeout(Duration(seconds: seconds + 3), onTimeout: () => '')
        .whenComplete(() => _stt.stop());
  }

  static const _words = {
    'beş': 5, 'altı': 6, 'yedi': 7, 'sekiz': 8, 'dokuz': 9, 'on': 10,
    'on bir': 11, 'on iki': 12, 'on üç': 13, 'on dört': 14, 'on beş': 15,
    'üç': 3, 'dört': 4, 'iki': 2, 'bir': 1,
  };

  int? _parseAge(String s) {
    final digits = RegExp(r'\d+').firstMatch(s);
    if (digits != null) return int.tryParse(digits.group(0)!);
    final t = s.toLowerCase();
    int? best;
    var bestLen = 0;
    _words.forEach((w, n) {
      if (t.contains(w) && w.length > bestLen) {
        best = n;
        bestLen = w.length;
      }
    });
    return best;
  }

  Future<ChildRecord> run({Future<void> Function()? snap}) async {
    await say('Merhaba! Adın ne?');
    final name = (await _listen()).trim();
    await snap?.call();

    await say('Kaç yaşındasın?');
    final age = _parseAge(await _listen());
    await snap?.call();

    final n = name.isEmpty ? '' : name;
    if (age != null && age < 7) {
      await say(ruleTextSmall(n));
    } else {
      await say(ruleTextBig(n));
    }

    await say('Anneni ya da babanı söyler misin? Kimin çocuğusun?');
    final parent = (await _listen(seconds: 8)).trim();
    await snap?.call();

    await say(age != null && age < 7
        ? 'Teşekkürler, çok iyisin!'
        : 'Anlaştık. Teşekkürler.');
    return ChildRecord(name, age, parent, DateTime.now());
  }

  /// Uslu çocuğa hikaye teklifi (hikayeler cihazda hazır, internet gerekmez).
  Future<void> offerStory(ChildRecord r) async {
    final n = r.name.isEmpty ? 'küçük dostum' : r.name;
    await say('$n, hikaye dinlemek ister misin? Evet ya da hayır de.');
    final a = (await _listen()).toLowerCase();
    if (a.contains('evet') || a.contains('olur') || a.contains('isterim')) {
      await say(_story(n));
    } else {
      await say('Tamam, canın isteyince söylersin.');
    }
  }

  /// Çocuk şarkı isterse adını söyler, [play] ile çalınır.
  Future<void> offerSong(Future<void> Function(String) play) async {
    await say('Şarkı ister misin? Şarkının adını söyle, ya da hayır de.');
    final a = (await _listen(seconds: 8)).trim();
    final l = a.toLowerCase();
    if (a.isEmpty || l == 'hayır' || l.contains('istemiyorum')) return;
    await play(a);
  }

  String _story(String n) {
    final stories = [
      'Bir varmış bir yokmuş. Küçük bir tilki, adı $n, ormanda parlak bir taş bulmuş. '
          'Taşı cebine saklamak istemiş ama sonra düşünmüş: bu taş arkadaşlarının da yüzünü güldürür. '
          'Taşı herkesle paylaşmış, orman bir anda ışıl ışıl olmuş. Paylaşınca her şey daha güzel olurmuş. '
          'Hikayem bitti, teşekkür ederim $n.',
      'Bir zamanlar $n adında sabırlı bir kaplumbağa varmış. Herkes ona yavaşsın demiş. '
          'O ise her gün küçük adımlarla yürümüş ve en sonunda dağın tepesine ilk o ulaşmış. '
          'Sabreden ve çalışan her zaman bir yere varırmış. Hikayem bitti, sağ ol $n.',
    ];
    return stories[DateTime.now().second % stories.length];
  }
}
