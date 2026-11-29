# Oda Guard v11b (Firebase'siz, ntfy + Gemini)

Kurulum aynı: repoya kopyala, push et, GitHub > Actions > Build APK > Run workflow, APK'yı iki telefona kur.
GitHub secret adı tam olarak `GEMINI_KEY` olmalı (Settings > Secrets and variables > Actions).

## v11'de yeni
Panel (senin telefonun):
- **? düğmesi (odaya sor):** alana soruyu yaz ("Çocuk ne yapıyor?"), ? bas. Kamera telefonu o an kare çeker, Gemini cevabı panele fotoğrafla yazar.
- **Günlük:** çocuk odadayken ~30 sn'de bir kısa not ("14:03 lego ile oynuyor"). Zaman çizelgesi olarak görürsün. Ana listede görünmez.
- **AI özet:** son 12 saatin kayıtlarından 3-4 cümlelik özet.
- **Bilmece / 20 Soru / Sayı:** kamera telefonunda sesli oyun başlatır.

Kamera telefonu:
- **Sesli uyarı** (anahtar var): kural ihlali uyarısında "eşyalara dikkat edelim" der. 7 yaş altı nazik, 7+ adıyla; 7+ ve üst üste ikinci uyarıda 4 sn siren.
- **Çocuk günlüğü** anahtarı: not almayı kapatır.
- **Karşılama sonrası:** kişiye özel hikaye (çocuğun adı + seçtiği konu), ardından menü: soru sor, bilmece, yirmi soru, sayı tahmini. "Hayır" deyince biter.

## Sınırlar
- Ücretsiz Gemini kotası: telefonda günlük yumuşak sınır 220 istek. Dolunca yapay zeka özellikleri sessizce kapanır, ertesi gün döner.
- Her yapay zeka özelliği kare/ses metni Google'a gönderir. Çocukların ebeveynleri bilsin.
- Şarkı özelliği bu sürümde yok (YouTube anahtarı akıştan çıkarılmıştı).
- Çocuğun yapay zekaya sorduğu sorular panele "oyun" olayı olarak düşer.

## v11b: akıcı canlı video
- İki telefon aynı Wi-Fi'deyken panelde "Canlı" düğmesi kesintisiz akış açar (saniyede ~10 kare, 480 piksel). Telefon yetişemezse kare hızı kendiliğinden düşer.
- Farklı ağdaysan eskisi gibi ~6 saniyede bir kare gelir (ücretsiz ntfy ile gerçek video mümkün değil).
- Akış sırasında internete kare gitmez, ntfy sınırı yenmez.

## Termux ile güncelleme
    pkg install unzip git
    termux-setup-storage
    cd ~/REPO_KLASORUN
    unzip -o /sdcard/Download/oda_guard_v11b.zip -d /data/data/com.termux/files/usr/tmp/og
    cp -r /data/data/com.termux/files/usr/tmp/og/oda_guard/lib/. lib/
    cp /data/data/com.termux/files/usr/tmp/og/oda_guard/KURULUM.md .
    git add -A && git commit -m "v11b" && git push
Sonra GitHub > Actions > Build APK > Run workflow.
