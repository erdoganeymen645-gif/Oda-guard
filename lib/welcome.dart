import 'dart:async';
import 'dart:math';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'ai.dart';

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

  /// Oyun/sohbet sonuçlarını panele yazmak için (main.dart bağlar).
  void Function(String text)? onLog;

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

  // ------------------------------------------------------------ v11 yardımcılar
  static String _norm(String s) {
    const map = {
      'İ': 'i', 'I': 'i', 'ı': 'i', 'ç': 'c', 'Ç': 'c', 'ğ': 'g', 'Ğ': 'g',
      'ö': 'o', 'Ö': 'o', 'ş': 's', 'Ş': 's', 'ü': 'u', 'Ü': 'u',
      'â': 'a', 'î': 'i', 'û': 'u',
    };
    final b = StringBuffer();
    for (final ch in s.split('')) {
      b.write(map[ch] ?? ch);
    }
    return b.toString().toLowerCase();
  }

  /// Yapay zeka cevabındaki işaretleri temizler (sesli okunacak).
  static String _clean(String s) => s
      .replaceAll(RegExp(r'[*#_`>]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  bool _isNo(String raw) {
    final a = _norm(raw).trim();
    return a.startsWith('hayir') || a.contains('istemiyorum') || a == 'yok';
  }

  bool _hit(String guess, String key) {
    if (key.isEmpty) return false;
    if (key.length <= 3) {
      return guess.split(RegExp(r'\s+')).contains(key);
    }
    return guess.contains(key);
  }

  String _nm(ChildRecord? r) => (r == null || r.name.isEmpty) ? '' : r.name;

  String _ageText(ChildRecord? r) {
    final a = r?.age;
    return a != null ? '$a yaşında' : 'yaşı bilinmeyen (büyük ihtimalle 6-10 yaş arası)';
  }

  // ------------------------------------------------------------------ Hikaye
  /// Uslu çocuğa hikaye teklifi. Yapay zeka açıksa çocuğun adıyla ve seçtiği
  /// konuyla yeni bir hikaye uydurur; olmazsa cihazdaki hazır hikayeler okunur.
  Future<void> offerStory(ChildRecord r) async {
    final n = r.name.isEmpty ? 'küçük dostum' : r.name;
    await say('$n, hikaye dinlemek ister misin? Evet ya da hayır de.');
    final a = _norm(await _listen());
    if (a.contains('evet') || a.contains('olur') || a.contains('isterim')) {
      String? text;
      if (Ai.hasKey) {
        await say('Hikaye neyle ilgili olsun? Mesela hayvanlar, uzay ya da korsanlar.');
        final theme = (await _listen(seconds: 6)).trim();
        final hero = _nm(r).isEmpty ? 'Bir çocuk' : _nm(r);
        final topic = theme.isEmpty ? 'güzel bir konuda' : '"$theme" konulu';
        text = await Ai.chat(
            'Sen bir çocuk hikayecisisin. $hero adlı ${_ageText(r)} çocuk için '
            '$topic kısa bir hikaye anlat. Kahramanın adı çocuğun adı olsun. '
            'En fazla 110 kelime, basit ve sıcak Türkçe. Korkutucu ya da şiddetli '
            'bir şey olmasın. Sonunda paylaşmak, sabır ya da dürüstlük gibi güzel '
            'bir mesaj olsun. Sadece hikaye metnini yaz; başlık, madde işareti, '
            'yıldız ve emoji kullanma.');
      }
      await say(text == null ? _story(n) : _clean(text));
    } else {
      await say('Tamam, canın isteyince söylersin.');
    }
  }

  // ------------------------------------------------------------ Soru-cevap
  /// Çocuk yapay zekaya soru sorar, çocuk diliyle sesli cevaplanır.
  Future<void> askLoop(ChildRecord? r) async {
    if (!Ai.hasKey) {
      await say('Şu an soru cevaplayamıyorum.');
      return;
    }
    for (var i = 0; i < 3; i++) {
      await say(i == 0
          ? 'Merak ettiğin bir şey var mı? Bana sorabilirsin. Yoksa hayır de.'
          : 'Başka bir şey merak ediyor musun?');
      final q = (await _listen(seconds: 8)).trim();
      if (q.isEmpty || _isNo(q)) return;
      final who = _nm(r).isEmpty ? '' : '${_nm(r)}, ';
      final ans = await Ai.chat(
          'Sen bir çocukla konuşan nazik ve sabırlı bir asistansın. Konuştuğun çocuk '
          '$who${_ageText(r)}. Sorusunu çocuğun anlayacağı basit Türkçeyle, en fazla '
          '3 kısa cümleyle, doğru bilgiyle cevapla. Tehlikeli, korkutucu ya da yetişkin '
          'konularda ve emin olmadığında "Bunu annene ya da babana sor" de. Çocuktan '
          'kişisel bilgi (adres, telefon gibi) isteme. Emoji, yıldız ve madde işareti '
          'kullanma. Soru: $q');
      onLog?.call('Çocuk yapay zekaya sordu: $q');
      await say(ans == null
          ? 'Şu an cevap veremedim, annene ya da babana da sorabilirsin.'
          : _clean(ans));
    }
  }

  // ---------------------------------------------------------------- Oyunlar
  static const _fallbackRiddles = [
    ('Dört ayağı var ama yürüyemez, üstünde yemek yeriz. Nedir?', 'masa'),
    ('Yağmurda açılır, güneşte kapanır. Nedir?', 'şemsiye'),
    ('Gece gökyüzünde parlar, bazen yarım bazen dolu olur. Nedir?', 'ay'),
  ];

  Future<void> riddle(ChildRecord? r) async {
    String q, a;
    final t = Ai.hasKey
        ? await Ai.chat('Bir çocuk için (${_ageText(r)}) Türkçe kısa bir bilmece yaz. '
            'Cevabı tek kelimelik bir nesne ya da hayvan olsun. Tam şu biçimde yaz, başka '
            'hiçbir şey ekleme:\nBİLMECE: <bilmece>\nCEVAP: <tek kelime>')
        : null;
    final m = t == null
        ? null
        : RegExp(r'B.LMECE:\s*(.+?)\s*CEVAP:\s*(.+)', dotAll: true, caseSensitive: false)
            .firstMatch(t);
    if (m != null) {
      q = _clean(m.group(1)!);
      a = _clean(m.group(2)!);
    } else {
      final f = _fallbackRiddles[Random().nextInt(_fallbackRiddles.length)];
      q = f.$1;
      a = f.$2;
    }
    final key = _norm(a).replaceAll(RegExp(r'[^a-z0-9 ]'), '').trim();
    await say('Bilmece zamanı! $q');
    var won = false;
    for (var i = 0; i < 2 && !won; i++) {
      final g = _norm(await _listen(seconds: 8));
      if (_hit(g, key)) {
        won = true;
      } else if (i == 0) {
        await say('Olmadı, bir daha dene.');
      }
    }
    await say(won ? 'Bildin, aferin!' : 'Doğru cevap: $a.');
    onLog?.call('Bilmece oyunu: ${won ? "bildi" : "bilemedi"} ($a)');
  }

  Future<void> twentyQ(ChildRecord? r) async {
    if (!Ai.hasKey) {
      await say('Bu oyun için yapay zeka lazım, şu an kapalı.');
      return;
    }
    await say('Yirmi soru oyunu! Aklından bir hayvan ya da eşya tut. Ben evet hayır '
        'soruları soracağım, sen evet ya da hayır diye cevap ver. Hazır olunca evet de.');
    await _listen(seconds: 8);
    final tr = <String>[];
    var result = 'tamamlanmadı';
    for (var i = 1; i <= 10; i++) {
      final t = await Ai.chat(
          'Yirmi soru oyunu oynuyoruz. Çocuk (${_ageText(r)}) aklından bir hayvan ya da '
          'eşya tuttu. Sen sadece evet/hayır soruları soruyorsun. Şimdiye kadar:\n'
          '${tr.isEmpty ? "Henüz soru sorulmadı." : tr.join("\n")}\n'
          'Ne olduğunu büyük ölçüde anladıysan "TAHMİN: <tek şey>", anlamadıysan '
          '"SORU: <tek kısa evet/hayır sorusu>" yaz. Başka hiçbir şey yazma. '
          'Bu $i. soru. ${i == 10 ? "Artık mutlaka TAHMİN yaz." : ""}');
      if (t == null) {
        await say('Bağlantı koptu, oyunu burada bitirelim.');
        break;
      }
      final s = _clean(t);
      final guess = RegExp(r'^TAHM.N:', caseSensitive: false).hasMatch(s);
      final body =
          s.replaceFirst(RegExp(r'^(SORU|TAHM.N):\s*', caseSensitive: false), '');
      if (guess) {
        await say('Bence bu $body. Doğru mu? Evet ya da hayır de.');
        final a = _norm(await _listen(seconds: 6));
        if (a.contains('evet') || a.contains('dogru')) {
          await say('Yaşasın, bildim!');
          result = 'yapay zeka bildi ($body)';
        } else {
          await say('Bilemedim, sen kazandın! Aferin sana.');
          result = 'çocuk kazandı';
        }
        break;
      }
      await say(body);
      final a = (await _listen(seconds: 6)).trim();
      tr.add('Soru: $body Cevap: ${a.isEmpty ? "(anlaşılmadı)" : a}');
    }
    onLog?.call('Yirmi soru oyunu: $result');
  }

  Future<void> numberGame(ChildRecord? r) async {
    final secret = 1 + Random().nextInt(10);
    await say('Aklımdan bir ile on arasında bir sayı tuttum. Tahmin et!');
    var won = false;
    for (var i = 0; i < 3 && !won; i++) {
      final g = _parseAge(await _listen(seconds: 6));
      if (g == null) {
        await say('Anlayamadım, tekrar söyle.');
      } else if (g == secret) {
        won = true;
      } else if (i < 2) {
        await say(g < secret ? 'Daha büyük bir sayı.' : 'Daha küçük bir sayı.');
      }
    }
    await say(won ? 'Bildin, harikasın!' : 'Bilemedin, sayı $secret idi.');
    onLog?.call('Sayı tahmin oyunu: ${won ? "bildi" : "bilemedi"} ($secret)');
  }

  /// Karşılama bitince: soru sor / bilmece / yirmi soru / sayı tahmini.
  Future<void> activityMenu(ChildRecord? r) async {
    for (var i = 0; i < 3; i++) {
      await say(i == 0
          ? 'Şimdi ne yapalım? Bana soru sorabilirsin, bilmece ya da yirmi soru '
              'oynayabiliriz, ya da sayı tahmin edebiliriz. İstemiyorsan hayır de.'
          : 'Başka bir şey yapalım mı?');
      final a = _norm(await _listen(seconds: 8));
      if (a.trim().isEmpty || _isNo(a)) return;
      if (a.contains('bilmece')) {
        await riddle(r);
      } else if (a.contains('yirmi') || a.contains('20')) {
        await twentyQ(r);
      } else if (a.contains('sayi')) {
        await numberGame(r);
      } else if (a.contains('soru')) {
        await askLoop(r);
      } else {
        await say('Tamam, sorun değil.');
        return;
      }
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
