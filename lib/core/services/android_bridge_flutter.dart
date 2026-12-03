import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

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

  static const MethodChannel _channel = MethodChannel('vaivart/android');
  static const EventChannel _eventChannel = EventChannel('vaivart/android_events');

  static String? filesDir;
  static String? cacheDir;
  static String? stagingDir;
  static int sdkInt = 0;
  static String? safUri;
  static String? safLabel;
  static AndroidCapabilities? capabilities;

  static Stream<dynamic>? _rawEvents;

  static Stream<dynamic> _events() {
    if (!Platform.isAndroid) return const Stream<dynamic>.empty();
    return _rawEvents ??= _eventChannel.receiveBroadcastStream().asBroadcastStream();
  }

  static Stream<AndroidProgressEvent> get progressStream => _events()
      .where((e) => e is Map && e['type'] == 'progress')
      .map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return AndroidProgressEvent(
          jobId: m['jobId'] as String? ?? '',
          progress: (m['progress'] as num?)?.toDouble() ?? 0.0,
          stage: m['stage'] as String? ?? '',
        );
      });

  static Stream<List<String>> get sharedFilesStream => _events()
      .where((e) => e is Map && e['type'] == 'sharedFiles')
      .map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        final list = m['paths'] as List?;
        return list?.whereType<String>().toList() ?? const <String>[];
      });

  static Stream<void> get cancelRequestedStream =>
      _events().where((e) => e is Map && e['type'] == 'cancelRequested');

  static Future<Map<String, dynamic>?> initPaths() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getPaths');
      if (res != null) {
        filesDir = res['filesDir'] as String?;
        cacheDir = res['cacheDir'] as String?;
        stagingDir = res['stagingDir'] as String?;
        sdkInt = (res['sdkInt'] as num?)?.toInt() ?? 0;
        safUri = res['safUri'] as String?;
        safLabel = res['safLabel'] as String?;
      }
      await refreshCapabilities();
      return res;
    } catch (_) {
      return null;
    }
  }

  static Future<AndroidCapabilities?> refreshCapabilities() async {
    if (!Platform.isAndroid) return null;
    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('getDeviceCapabilities');
      if (res == null) return null;
      safUri = res['safUri'] as String?;
      safLabel = res['safLabel'] as String?;
      sdkInt = (res['sdkInt'] as num?)?.toInt() ?? sdkInt;
      final caps = AndroidCapabilities(
        sdkInt: sdkInt,
        allowMediaLibraryScan: res['allowMediaLibraryScan'] as bool? ?? false,
        audioEncoders: res['audioEncoders'] as String? ?? '',
        h264Hw: res['h264Hw'] as bool? ?? false,
        hevcHw: res['hevcHw'] as bool? ?? false,
        vp9Enc: res['vp9Enc'] as bool? ?? false,
        vp8Enc: res['vp8Enc'] as bool? ?? false,
        aacEnc: res['aacEnc'] as bool? ?? false,
        opusEnc: res['opusEnc'] as bool? ?? false,
        opusOggMux: res['opusOggMux'] as bool? ?? false,
        hasLegacyWritePermission:
            res['hasLegacyWritePermission'] as bool? ?? false,
        hasMediaLibraryPermission:
            res['hasMediaLibraryPermission'] as bool? ?? false,
        hasNotificationPermission:
            res['hasNotificationPermission'] as bool? ?? false,
        safUri: safUri,
        safLabel: safLabel,
      );
      capabilities = caps;
      return caps;
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> consumeInitialSharedFiles() async {
    if (!Platform.isAndroid) return const [];
    try {
      final list =
          await _channel.invokeListMethod<String>('consumeInitialSharedFiles');
      return list ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<Map<String, String?>?> pickSafOutputFolder() async {
    if (!Platform.isAndroid) return null;
    final res =
        await _channel.invokeMapMethod<String, String?>('pickSafOutputFolder');
    if (res != null) {
      safUri = res['uri'];
      safLabel = res['label'];
      await refreshCapabilities();
    }
    return res;
  }

  static Future<bool> clearCustomOutputFolder() async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('clearCustomOutputFolder') ?? false;
    safUri = null;
    safLabel = null;
    await refreshCapabilities();
    return ok;
  }

  static Future<bool> ensureLegacyWritePermission() async {
    if (!Platform.isAndroid) return true;
    return await _channel.invokeMethod<bool>('ensureLegacyWritePermission') ??
        false;
  }

  static Future<bool> requestMediaLibraryPermission() async {
    if (!Platform.isAndroid) return false;
    final ok =
        await _channel.invokeMethod<bool>('requestMediaLibraryPermission') ??
            false;
    await refreshCapabilities();
    return ok;
  }

  static Future<bool> requestNotificationPermissionIfNeeded() async {
    if (!Platform.isAndroid) return true;
    return await _channel
            .invokeMethod<bool>('requestNotificationPermissionIfNeeded') ??
        false;
  }

  static Future<void> startForegroundBatch({
    required String title,
    required String subtitle,
    int percent = -1,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('startForegroundBatch', {
        'title': title,
        'subtitle': subtitle,
        'percent': percent,
      });
    } catch (_) {}
  }

  static Future<void> stopForegroundBatch() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopForegroundBatch');
    } catch (_) {}
  }

  static Future<AndroidExportResult?> exportToOutput({
    required String stagingPath,
    String? preferredName,
  }) async {
    if (!Platform.isAndroid) return null;
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'exportToOutput',
      {
        'stagingPath': stagingPath,
        if (preferredName != null) 'preferredName': preferredName,
      },
    );
    if (res == null) return null;
    return AndroidExportResult(
      displayPath: res['displayPath'] as String? ?? stagingPath,
      contentUri: res['contentUri'] as String? ?? stagingPath,
      fileName: res['fileName'] as String? ?? '',
    );
  }

  static Future<bool> openOutput(String uriOrPath,
      {String? fileNameHint}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openOutput', {
            'uriOrPath': uriOrPath,
            if (fileNameHint != null) 'fileNameHint': fileNameHint,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareOutput(String uriOrPath,
      {String? fileNameHint}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('shareOutput', {
            'uriOrPath': uriOrPath,
            if (fileNameHint != null) 'fileNameHint': fileNameHint,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> outputExists(String uriOrPath) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('outputExists', {
            'uriOrPath': uriOrPath,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openUrl(String url) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> convertMedia({
    required String jobId,
    required String sourcePath,
    required String outPath,
    required String targetFormat,
    String? resolution,
  }) async {
    final res = await _channel.invokeMethod<String>('convertMedia', {
      'jobId': jobId,
      'sourcePath': sourcePath,
      'outPath': outPath,
      'targetFormat': targetFormat,
      if (resolution != null) 'resolution': resolution,
    });
    return res ?? outPath;
  }

  static Future<String> mergeVideos({
    required String jobId,
    required List<String> sourcePaths,
    required String outPath,
  }) async {
    final res = await _channel.invokeMethod<String>('mergeVideos', {
      'jobId': jobId,
      'sourcePaths': sourcePaths,
      'outPath': outPath,
    });
    return res ?? outPath;
  }

  static Future<void> cancelJob([String? jobId]) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cancelJob', {
        if (jobId != null) 'jobId': jobId,
      });
    } catch (_) {}
  }

  static Future<String> decodeAndConvertImage({
    required String sourcePath,
    required String outPath,
    required String targetFormat,
    int? targetWidth,
    int? targetHeight,
  }) async {
    final res = await _channel.invokeMethod<String>('decodeAndConvertImage', {
      'sourcePath': sourcePath,
      'outPath': outPath,
      'targetFormat': targetFormat,
      if (targetWidth != null) 'targetWidth': targetWidth,
      if (targetHeight != null) 'targetHeight': targetHeight,
    });
    return res ?? outPath;
  }

  static Future<String> prepareImageForPdf({
    required String sourcePath,
    required String outPath,
    int maxDimension = 2400,
  }) async {
    final res = await _channel.invokeMethod<String>('prepareImageForPdf', {
      'sourcePath': sourcePath,
      'outPath': outPath,
      'maxDimension': maxDimension,
    });
    return res ?? outPath;
  }

  static Future<int> getPdfPageCount(String sourcePath) async {
    final count = await _channel.invokeMethod<int>('getPdfPageCount', {
      'sourcePath': sourcePath,
    });
    return count ?? 0;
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
    final list = await _channel.invokeListMethod<String>('renderPdfPages', {
      'jobId': jobId,
      'sourcePath': sourcePath,
      'outDir': outDir,
      'baseName': baseName,
      'format': format,
      'dpi': dpi,
      if (pages != null) 'pages': pages,
      'bundleZip': bundleZip,
    });
    return list ?? const [];
  }

  static Future<String> renderHtmlToPdf({
    required String sourcePath,
    required String outPath,
  }) async {
    final res = await _channel.invokeMethod<String>('renderHtmlToPdf', {
      'sourcePath': sourcePath,
      'outPath': outPath,
    });
    return res ?? outPath;
  }

  static Future<int> getCacheUsageBytes() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _channel.invokeMethod<int>('getCacheUsageBytes') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<int> clearTempCache() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _channel.invokeMethod<int>('clearTempCache') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<bool> deleteCachedFile(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('deleteCachedFile', {
            'path': path,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
