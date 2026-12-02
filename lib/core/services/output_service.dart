import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/engine_config.dart';
import 'android_bridge.dart';

/// Manages persistent output directory configurations and fallback system downloads pathing.
class OutputService {
  static const _key = 'output_dir';
  static String? _cachedOutputDir;

  static void resetCacheForTesting() {
    _cachedOutputDir = null;
  }

  static String getOutputDirSync() {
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

  static Future<void> setOutputDir(String path) async {
    _cachedOutputDir = path;
    await EngineConfig.writeConfigValue(_key, path);
  }
}
