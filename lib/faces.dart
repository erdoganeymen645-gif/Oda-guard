import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class Faces {
  /// Birkaç fotoğraf arasından en iyi portreyi seçer:
  /// büyük yüz + kameraya dönük + gözler açık. Ayrıca yüz sayısını verir.
  /// Hiç yüz bulunamazsa ilk fotoğrafı ve 0 döner.
  static Future<({String path, int faces})> pickBest(List<String> paths) async {
    final detector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        performanceMode: FaceDetectorMode.accurate,
      ),
    );
    var bestPath = paths.first;
    var bestScore = -1.0;
    var bestCount = 0;
    try {
      for (final p in paths) {
        final faces = await detector.processImage(InputImage.fromFilePath(p));
        if (faces.isEmpty) continue;
        // Bu karedeki en iyi yüz puanı
        var frameScore = 0.0;
        for (final f in faces) {
          final area = f.boundingBox.width * f.boundingBox.height;
          final yaw = (f.headEulerAngleY ?? 0).abs();
          final frontal = (1 - yaw / 90).clamp(0.0, 1.0);
          final eyes = ((f.leftEyeOpenProbability ?? 1) +
                  (f.rightEyeOpenProbability ?? 1)) /
              2;
          final s = area * frontal * (0.5 + 0.5 * eyes);
          if (s > frameScore) frameScore = s;
        }
        if (frameScore > bestScore) {
          bestScore = frameScore;
          bestPath = p;
          bestCount = faces.length;
        }
      }
    } catch (_) {
      // ML Kit hatası olursa ilk fotoğrafla devam et
    } finally {
      await detector.close();
    }
    return (path: bestPath, faces: bestCount);
  }
}
