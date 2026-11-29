import 'package:local_auth/local_auth.dart';

class Lock {
  /// Parmak izi / yüz / telefon PIN'i ile kilidi açar.
  /// Telefonda hiç ekran kilidi yoksa kilit atlanır (kendini dışarıda bırakma).
  static Future<bool> unlock() async {
    final auth = LocalAuthentication();
    try {
      if (!await auth.isDeviceSupported()) return true;
      return await auth.authenticate(
        localizedReason: 'Oda Guard kilidini aç',
        options: const AuthenticationOptions(stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }
}
