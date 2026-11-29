"""CI'da `flutter create` sonrası Android projesini Oda Guard için ayarlar."""
import glob
import pathlib
import re
import shutil
import sys

root = pathlib.Path("android")


def fail(msg):
    print("HATA:", msg)
    sys.exit(1)


# 1) google-services.json
if not pathlib.Path("google-services.json").exists():
    fail("Repo köküne google-services.json koymayı unutmuşsun.")
shutil.copy("google-services.json", root / "app" / "google-services.json")

# 2) Google services eklentisi (settings.gradle.kts)
p = root / "settings.gradle.kts"
s = p.read_text()
if "com.google.gms.google-services" not in s:
    s2 = s.replace(
        'id("com.android.application")',
        'id("com.google.gms.google-services") version "4.4.2" apply false\n'
        '    id("com.android.application")',
        1,
    )
    if s2 == s:
        fail("settings.gradle.kts beklenen biçimde değil")
    p.write_text(s2)

# 3) app/build.gradle.kts: eklenti + minSdk 23
p = root / "app" / "build.gradle.kts"
s = p.read_text()
s2 = s.replace(
    'id("com.android.application")',
    'id("com.android.application")\n    id("com.google.gms.google-services")',
    1,
)
s2 = s2.replace("minSdk = flutter.minSdkVersion", "minSdk = 23")
if s2 == s or "minSdk = 23" not in s2:
    fail("app/build.gradle.kts beklenen biçimde değil")
p.write_text(s2)

# 4) Manifest: izinler + konuşma servisleri
p = root / "app" / "src" / "main" / "AndroidManifest.xml"
s = p.read_text()
perms = "".join(
    f'    <uses-permission android:name="android.permission.{n}"/>\n'
    for n in ["CAMERA", "RECORD_AUDIO", "INTERNET", "USE_BIOMETRIC",
              "POST_NOTIFICATIONS", "WAKE_LOCK"]
)
s, n = re.subn(r"(<manifest[^>]*>)", r"\1\n" + perms, s, count=1)
if n != 1:
    fail("AndroidManifest.xml'de <manifest> bulunamadı")
queries = (
    "<queries>\n"
    '        <intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>\n'
    '        <intent><action android:name="android.speech.RecognitionService"/></intent>'
)
if "<queries>" not in s:
    fail("AndroidManifest.xml'de <queries> bulunamadı")
s = s.replace("<queries>", queries, 1)
p.write_text(s)

# 5) MainActivity: biyometrik kilit için FlutterFragmentActivity
files = glob.glob("android/app/src/main/kotlin/**/MainActivity.kt", recursive=True)
if not files:
    fail("MainActivity.kt bulunamadı")
mp = pathlib.Path(files[0])
pkg = re.search(r"^package\s+(\S+)", mp.read_text(), re.M).group(1)
mp.write_text(
    f"package {pkg}\n\n"
    "import io.flutter.embedding.android.FlutterFragmentActivity\n\n"
    "class MainActivity : FlutterFragmentActivity()\n"
)
print("Android ayarları tamam")
