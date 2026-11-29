# Oda Guard kurulum (Faz 1 + Karşılama + Faz 2)

## 1. Proje
1. `flutter create oda_guard`
2. Bu klasördeki `pubspec.yaml` ve `lib/` içindeki 5 dosyayı (`main`, `welcome`, `cloud`, `panel`) projeye kopyala.
3. `assets/alarm.wav` adıyla bir siren sesi koy.
4. `android/app/src/main/AndroidManifest.xml` içine:
   ```xml
   <uses-permission android:name="android.permission.CAMERA"/>
   <uses-permission android:name="android.permission.RECORD_AUDIO"/>
   <uses-permission android:name="android.permission.INTERNET"/>
   ```
5. `android/app/build.gradle` içinde `minSdkVersion` en az 23 olsun (Firebase için).

## 2. Firebase (ücretsiz, kredi kartı gerekmez)
1. https://console.firebase.google.com → "Proje ekle" (Analytics kapalı olabilir).
2. Proje içinde **Build → Firestore Database → Veritabanı oluştur** (konum seç, "test modu" ile başla).
3. Bilgisayarda: `dart pub global activate flutterfire_cli`, sonra proje klasöründe `flutterfire configure` (projeni seç, Android seç). Bu komut `lib/firebase_options.dart` dosyasını üretir.
4. `flutter pub get`

## 3. Çalıştırma
- Şarkı özelliği için YouTube Data API anahtarını koda yazma, çalıştırırken ver:
  `flutter run --dart-define=YT_API_KEY=anahtarin` (APK için: `flutter build apk --dart-define=YT_API_KEY=anahtarin`). Anahtarı GitHub'a yükleme.
- Eski telefonda: `flutter run` → oda kodu yaz → "Kamera telefonu".
- Kendi telefonunda: aynı uygulama, **aynı oda kodu** → "Panel".

## Güvenlik notu
Test modu 30 gün sonra kapanır ve herkese açıktır. Oda kodunu uzun ve tahmin edilmesi zor yap, misafirlik bitince Firestore'daki `rooms` kaydını sil. Sonraki aşamada kimlik doğrulama ekleriz.

## Bu sürümde olanlar
- Kamera telefonu: önizleme, ön/arka kamera, fener, alarm, hareket algılama + fotoğraf
- Karşılama modu: ad/yaş sorma, yaşa göre kurallar (küçük sevecen, 7+ delikanlıca), kimin çocuğu sorusu
- Panel: olay listesi (fotoğraflı), uzaktan fener/alarm/sustur, yazdığın mesajı kamera telefonuna sesli okutma
- Canlı izleme: ~2 saniyede bir yenilenen siyah-beyaz kare (gerçek video değil)
- Panel açıkken yeni olayda titreşim + sistem sesi

## Yüz portresi, ısı haritası, özet
- Karşılamada her cevabın ardından kare çekilir, ML Kit en büyük, kameraya dönük, gözleri açık yüzü seçer. Panele o fotoğraf ve "N yüz görüldü" yazısı gider.
- Panelde ızgara düğmesi: nöbet sırasında biriken hareket yoğunluğunu renkli harita olarak gönderir (kırmızı çok hareket).
- Panelde özet düğmesi: son 24 saatteki olay sayıları ve en yoğun hareket saati.
- İlk derlemede ML Kit nedeniyle `flutter run` uzun sürebilir. `minSdkVersion` 23 kalsın.

## Kilit, ani ses, bildirim, yapay zeka
- **Kilit:** uygulama açılırken parmak izi / telefon PIN'i sorar. `MainActivity.kt` içinde `FlutterActivity` yerine `FlutterFragmentActivity` yaz ve manifeste `USE_BIOMETRIC` izni ekle.
- **Ani ses:** nöbet açıkken 85 dB üstü ses olay olarak panele düşer (cam kırılması, bağırma, düşme). Sesin türünü ayırt etmez.
- **Kapalıyken bildirim + yapay zeka açıklaması:** `functions/` klasörü. Firebase'in Blaze (kullandıkça öde) planı gerekir, ücretsiz kotası vardır ama kart ister.
  1. `npm install -g firebase-tools`, `firebase login`, proje kökünde `firebase init functions` (JavaScript, Node 20), sonra `functions/` içindeki iki dosyayı bu dosyalarla değiştir.
  2. Yapay zeka açıklaması için Anthropic API anahtarı gerekir: `firebase functions:secrets:set ANTHROPIC_API_KEY`
  3. `firebase deploy --only functions`
  - Yapay zeka istemezsen `index.js` içinden `secrets` satırını ve `describePhoto` çağrısını sil, sadece bildirim gider.
  - Not: yapay zeka açıklaması fotoğrafı üçüncü bir servise gönderir. Tek kareden niyet anlaşılamadığı için sadece görüleni tarif eder, kazara/kasten kararı vermez.

## Şarkı özelliği
- Karşılamada hikayeden sonra çocuk şarkı adını söyler, YouTube'da aranıp çalınır (güvenli arama açık).
- Panelde nota düğmesiyle sen de şarkı açabilirsin, duraklat düğmesiyle durdurursun.

## Bilinen sınırlar
- Uygulama kapalıyken telefona bildirim gelmez (bunun için bulut fonksiyonu gerekir, sonraki tur).
- Canlı kare ve kamera akışı şimdilik Android için.
- Mikrofon konuşma tanımaya ayrıldı, sesle ses sınıflandırma (kırılma, pırt) sonraki tur.
