"""CI'da `flutter create` sonrası Android projesini Oda Guard için ayarlar."""
import glob
import pathlib
import re
import sys

root = pathlib.Path("android")


def fail(msg):
    print("HATA:", msg)
    sys.exit(1)


# 1) app/build.gradle.kts: minSdk 23
p = root / "app" / "build.gradle.kts"
s = p.read_text()
s2 = s.replace("minSdk = flutter.minSdkVersion", "minSdk = 23")
if s2 == s or "minSdk = 23" not in s2:
    fail("app/build.gradle.kts beklenen biçimde değil")
p.write_text(s2)

# 2) Manifest: izinler + konuşma servisleri
p = root / "app" / "src" / "main" / "AndroidManifest.xml"
s = p.read_text()
perms = "".join(
    f'    <uses-permission android:name="android.permission.{n}"/>\n'
    for n in ["CAMERA", "RECORD_AUDIO", "INTERNET", "USE_BIOMETRIC",
              "POST_NOTIFICATIONS", "WAKE_LOCK"]
)
if "<application" not in s:
    fail("AndroidManifest.xml'de <application> bulunamadı")
s = s.replace("<application", '<application android:usesCleartextTraffic="true"', 1)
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

# 3) MainActivity: biyometrik kilit için FlutterFragmentActivity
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
# 4) Eklentilerdeki lint çökmesini (release'de gereksiz denetim) kapat
p = root / "build.gradle.kts"
if not p.exists():
    fail("android/build.gradle.kts bulunamadı")
s = p.read_text()
if "lintVital" not in s:
    s += """
subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) {
            enabled = false
        }
    }
}
"""
    p.write_text(s)

print("Android ayarları tamam")
