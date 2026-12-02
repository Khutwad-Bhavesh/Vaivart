class AndroidBridge {
  AndroidBridge._();

  static String? filesDir;
  static String? cacheDir;
  static String? downloadsDir;

  static Future<Map<String, dynamic>?> initPaths() async => null;

  static Future<String?> exportToDownloads(String sourcePath) async => null;

  static Future<bool> openPath(String path) async => false;

  static Future<String> renderPdfFirstPage({
    required String sourcePath,
    required String outPath,
    required String format,
    int dpi = 200,
  }) async {
    throw UnsupportedError('Android PdfRenderer is only available on Android.');
  }

  static Future<String> decodeHeicToImage({
    required String sourcePath,
    required String outPath,
    required String format,
  }) async {
    throw UnsupportedError('Android ImageDecoder is only available on Android.');
  }
}
