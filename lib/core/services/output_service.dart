import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/engine_config.dart';
import 'android_bridge.dart';

/// Manages persistent output directory configurations, Android staging pathing,
/// and human-readable display paths (Downloads/Vaivart or custom SAF folder).
class OutputService {
  static const _key = 'output_dir';
  static String? _cachedOutputDir;

  static void resetCacheForTesting() {
    _cachedOutputDir = null;
  }

  static String getOutputDirSync() {
    if (Platform.isAndroid) {
      final staging = AndroidBridge.stagingDir ??
          Platform.environment['VAIVART_STAGING_DIR'] ??
          p.join(AndroidBridge.cacheDir ?? Directory.systemTemp.path,
              'vaivart_staging');
      try {
        final dir = Directory(staging);
        if (!dir.existsSync()) dir.createSync(recursive: true);
      } catch (_) {}
      return staging;
    }

    if (_cachedOutputDir != null) return _cachedOutputDir!;
    final configured = EngineConfig.readConfigValueSync(_key);
    if (configured is String &&
        configured.isNotEmpty &&
        !(Platform.isAndroid && configured == '/')) {
      _cachedOutputDir = configured;
      return configured;
    }

    if (Platform.isAndroid) {
      final androidDir = AndroidBridge.downloadsDir ??
          Platform.environment['VAIVART_OUTPUT_DIR'] ??
          p.join(EngineConfig.homeDir, 'Downloads');
      try {
        final dir = Directory(androidDir);
        if (!dir.existsSync()) dir.createSync(recursive: true);
      } catch (_) {}
      _cachedOutputDir = androidDir;
      return androidDir;
    }

    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '.';
    final downloadsDir = Directory(p.join(home, 'Downloads'));
    if (downloadsDir.existsSync()) {
      _cachedOutputDir = downloadsDir.path;
      return downloadsDir.path;
    }
    _cachedOutputDir = Directory.current.path;
    return _cachedOutputDir!;
  }

  static Future<String> getOutputDir() async => getOutputDirSync();

  /// Human-readable output folder shown in UI (Downloads/Vaivart or SAF folder on Android).
  static String getDisplayOutputLocation() {
    if (Platform.isAndroid) {
      final label = AndroidBridge.safLabel;
      if (label != null && label.isNotEmpty) {
        return '$label (Custom Folder)';
      }
      return 'Downloads/Vaivart';
    }
    return getOutputDirSync();
  }

  static Future<void> setOutputDir(String path) async {
    _cachedOutputDir = path;
    await EngineConfig.writeConfigValue(_key, path);
  }
}
