import 'dart:io';
import 'package:flutter/services.dart';

class AndroidBridge {
  AndroidBridge._();

  static const MethodChannel _channel = MethodChannel('vaivart/android');

  static String? filesDir;
  static String? cacheDir;
  static String? downloadsDir;

  static Future<Map<String, dynamic>?> initPaths() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getPaths');
      if (res != null) {
        filesDir = res['filesDir'] as String?;
        cacheDir = res['cacheDir'] as String?;
        downloadsDir = res['downloadsDir'] as String?;
      }
      return res;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> exportToDownloads(String sourcePath) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>(
        'exportToDownloads',
        {'sourcePath': sourcePath},
      );
    } catch (_) {
      return null;
    }
  }

  static Future<bool> openPath(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMethod<bool>('openPath', {'path': path});
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> renderPdfFirstPage({
    required String sourcePath,
    required String outPath,
    required String format,
    int dpi = 200,
  }) async {
    final res = await _channel.invokeMethod<String>('renderPdfFirstPage', {
      'sourcePath': sourcePath,
      'outPath': outPath,
      'format': format,
      'dpi': dpi,
    });
    return res ?? outPath;
  }

  static Future<String> decodeHeicToImage({
    required String sourcePath,
    required String outPath,
    required String format,
  }) async {
    final res = await _channel.invokeMethod<String>('decodeHeicToImage', {
      'sourcePath': sourcePath,
      'outPath': outPath,
      'format': format,
    });
    return res ?? outPath;
  }
}
