import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/engine_config.dart';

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
    if (configured is String && configured.isNotEmpty) {
      _cachedOutputDir = configured;
      return configured;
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
