# Oda Guard (Wi-Fi modu, Firebase yok)

1. GitHub'a yükle, Actions > Build APK > Run workflow, Releases'ten APK'yı indir.
2. Yapay zeka (fotoğraf açıklaması + çocukla sohbet) için aistudio.google.com'dan ücretsiz bir Gemini anahtarı al, GitHub'da `GEMINI_API_KEY` secret'ı olarak ekle. Anahtar yoksa bu iki özellik kapalı kalır, uygulamanın geri kalanı çalışır.
3. YouTube şarkısı için GitHub'da Settings > Secrets > Actions > `YT_API_KEY` ekle (isteğe bağlı).
4. APK'yı iki telefona kur.
5. Eski telefon: uygulamayı aç, bir oda kodu yaz (en az 6 karakter), "Kamera telefonu". Üstte IP adresi görünür.
6. Kendi telefonun: aynı oda kodunu ve o IP adresini yaz, "Panel".

Notlar
- İki telefon AYNI Wi-Fi'de olmalı. Misafir ağı / "cihaz izolasyonu" açık ağlarda çalışmaz.
- Kamera telefonunda uygulama açık ve ekran açık kalmalı, şarjda olmalı (Geliştirici seçenekleri > Açık kal).
- Uygulama kapalıyken bildirim yok. Panel açıkken yeni olayda titreşim ve ses olur.
- Evin dışından izleme yok (Wi-Fi modu).

## Gizli mod ve otomatik akış
- Kamera telefonunda göz simgesi (Gizli mod): ekran kararır, kamera ve algılama çalışır. Çıkmak için ekrana uzun bas. Ekran parlaklığını da en aza indir.
- Misafir modunda akış kendiliğinden: hareket (kapı açılınca) > karşılama (ad, yaş, kurallar, anne/baba) > hikaye teklifi > şarkı teklifi > yapay zeka sohbeti. Karşılamadan sonraki 30 dakika boyunca hareket olursa adıyla uyarı (7+ için siren) verir, karşılama tekrarlanmaz.
- Telefonu kapıya bakacak şekilde yerleştir. Bölge seçimi henüz yok, görüntüdeki her hareket tetikler.
