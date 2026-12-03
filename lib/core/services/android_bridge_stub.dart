import 'dart:async';

class AndroidExportResult {
  final String displayPath;
  final String contentUri;
  final String fileName;

  const AndroidExportResult({
    required this.displayPath,
    required this.contentUri,
    required this.fileName,
  });
}

class AndroidCapabilities {
  final int sdkInt;
  final bool allowMediaLibraryScan;
  final String audioEncoders;
  final bool h264Hw;
  final bool hevcHw;
  final bool vp9Enc;
  final bool vp8Enc;
  final bool aacEnc;
  final bool opusEnc;
  final bool opusOggMux;
  final bool hasLegacyWritePermission;
  final bool hasMediaLibraryPermission;
  final bool hasNotificationPermission;
  final String? safUri;
  final String? safLabel;

  const AndroidCapabilities({
    this.sdkInt = 0,
    this.allowMediaLibraryScan = false,
    this.audioEncoders = '',
    this.h264Hw = false,
    this.hevcHw = false,
    this.vp9Enc = false,
    this.vp8Enc = false,
    this.aacEnc = false,
    this.opusEnc = false,
    this.opusOggMux = false,
    this.hasLegacyWritePermission = false,
    this.hasMediaLibraryPermission = false,
    this.hasNotificationPermission = false,
    this.safUri,
    this.safLabel,
  });
}

class AndroidProgressEvent {
  final String jobId;
  final double progress;
  final String stage;

  const AndroidProgressEvent({
    required this.jobId,
    required this.progress,
    required this.stage,
  });
}

class AndroidBridge {
  AndroidBridge._();

  static String? filesDir;
  static String? cacheDir;
  static String? stagingDir;
  static int sdkInt = 0;
  static String? safUri;
  static String? safLabel;
  static AndroidCapabilities? capabilities;

  static Stream<AndroidProgressEvent> get progressStream =>
      const Stream<AndroidProgressEvent>.empty();

  static Stream<List<String>> get sharedFilesStream =>
      const Stream<List<String>>.empty();

  static Stream<void> get cancelRequestedStream =>
      const Stream<void>.empty();

  static Future<Map<String, dynamic>?> initPaths() async => null;

  static Future<AndroidCapabilities?> refreshCapabilities() async => null;

  static Future<List<String>> consumeInitialSharedFiles() async => const [];

  static Future<Map<String, String?>?> pickSafOutputFolder() async => null;

  static Future<bool> clearCustomOutputFolder() async => false;

  static Future<bool> ensureLegacyWritePermission() async => true;

  static Future<bool> requestMediaLibraryPermission() async => false;

  static Future<bool> requestNotificationPermissionIfNeeded() async => true;

  static Future<void> startForegroundBatch({
    required String title,
    required String subtitle,
    int percent = -1,
  }) async {}

  static Future<void> stopForegroundBatch() async {}

  static Future<AndroidExportResult?> exportToOutput({
    required String stagingPath,
    String? preferredName,
  }) async =>
      null;

  static Future<bool> openOutput(String uriOrPath,
          {String? fileNameHint}) async =>
      false;

  static Future<bool> shareOutput(String uriOrPath,
          {String? fileNameHint}) async =>
      false;

  static Future<bool> outputExists(String uriOrPath) async => false;

  static Future<bool> openUrl(String url) async => false;

  static Future<String> convertMedia({
    required String jobId,
    required String sourcePath,
    required String outPath,
    required String targetFormat,
    String? resolution,
  }) async {
    throw UnsupportedError('Android Media3 is only available on Android.');
  }

  static Future<String> mergeVideos({
    required String jobId,
    required List<String> sourcePaths,
    required String outPath,
  }) async {
    throw UnsupportedError('Android Media3 is only available on Android.');
  }

  static Future<void> cancelJob([String? jobId]) async {}

  static Future<String> decodeAndConvertImage({
    required String sourcePath,
    required String outPath,
    required String targetFormat,
    int? targetWidth,
    int? targetHeight,
  }) async {
    throw UnsupportedError('Android ImageDecoder is only available on Android.');
  }

  static Future<String> prepareImageForPdf({
    required String sourcePath,
    required String outPath,
    int maxDimension = 2400,
  }) async {
    throw UnsupportedError('Android ImageDecoder is only available on Android.');
  }

  static Future<int> getPdfPageCount(String sourcePath) async {
    throw UnsupportedError('Android PdfRenderer is only available on Android.');
  }

  static Future<List<String>> renderPdfPages({
    required String jobId,
    required String sourcePath,
    required String outDir,
    required String baseName,
    required String format,
    int dpi = 200,
    List<int>? pages,
    bool bundleZip = false,
  }) async {
    throw UnsupportedError('Android PdfRenderer is only available on Android.');
  }

  static Future<String> renderHtmlToPdf({
    required String sourcePath,
    required String outPath,
  }) async {
    throw UnsupportedError('Android WebView PDF is only available on Android.');
  }

  static Future<int> getCacheUsageBytes() async => 0;

  static Future<int> clearTempCache() async => 0;

  static Future<bool> deleteCachedFile(String path) async => false;
}
