import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../services/android_bridge.dart';
import 'tool_resolver.dart';

enum EngineType { lightweight, powerful, manual }

enum FfmpegBuildType { gpl, lgpl }

/// Configures and manages conversion engine profiles (Lightweight, Powerful, Manual)
/// and persistent application settings in a single lightweight config file.
class EngineConfig {
  static bool get isAndroid => Platform.isAndroid;
  static bool get isDesktop =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  static Map<String, dynamic>? _configCache;
  static EngineType? _cachedEngine;
  static FfmpegBuildType? _cachedFfmpegBuild;
  static bool? _cachedOnboarded;
  static String? configDirOverride;

  static void resetCacheForTesting() {
    _configCache = null;
    _cachedEngine = null;
    _cachedFfmpegBuild = null;
    _cachedOnboarded = null;
  }

  static String get homeDir {
    if (Platform.isAndroid) {
      return AndroidBridge.filesDir ??
          Platform.environment['HOME'] ??
          Directory.systemTemp.path;
    }
    return Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
  }

  static String getConfigDirPath() =>
      configDirOverride ?? p.join(homeDir, '.config', 'vaivart');

  static File _getConfigFile() =>
      File(p.join(getConfigDirPath(), 'config.json'));

  static Map<String, dynamic> _readConfigSync() {
    if (_configCache != null) return _configCache!;
    final configFile = _getConfigFile();
    Map<String, dynamic> data = {};
    if (configFile.existsSync()) {
      try {
        final decoded = jsonDecode(configFile.readAsStringSync());
        if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    _configCache = data;
    return data;
  }

  static Future<void> _writeConfigKey(String key, dynamic value) async {
    final data = Map<String, dynamic>.from(_readConfigSync());
    data[key] = value;
    _configCache = data;
    try {
      final configFile = _getConfigFile();
      await configFile.parent.create(recursive: true);
      await configFile.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  static dynamic readConfigValueSync(String key) => _readConfigSync()[key];

  static Future<void> writeConfigValue(String key, dynamic value) =>
      _writeConfigKey(key, value);

  /// Migrates legacy SharedPreferences flags from v1.2.0 if present.
  static Map<String, dynamic>? _readLegacySharedPrefsSync() {
    final candidates = <String>[];
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null && appData.isNotEmpty) {
        candidates.add(p.join(appData, 'com.vaivart', 'Vaivart', 'shared_preferences.json'));
        candidates.add(p.join(appData, 'VaivartA App', 'vaivart', 'shared_preferences.json'));
        candidates.add(p.join(appData, 'com.example', 'vaivart', 'shared_preferences.json'));
      }
    } else if (Platform.isLinux) {
      final dataHome = Platform.environment['XDG_DATA_HOME'] ??
          p.join(homeDir, '.local', 'share');
      candidates.add(p.join(dataHome, 'com.vaivart.vaivart', 'shared_preferences.json'));
      candidates.add(p.join(dataHome, 'vaivart', 'shared_preferences.json'));
    }

    for (final path in candidates) {
      final file = File(path);
      if (!file.existsSync()) continue;
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  static bool isOnboardedSync() {
    if (_cachedOnboarded != null) return _cachedOnboarded!;
    final data = _readConfigSync();
    final stored = data['onboarded'];
    if (stored is bool) {
      _cachedOnboarded = stored;
      return stored;
    }

    final legacy = _readLegacySharedPrefsSync();
    if (legacy != null) {
      final legacyOnboarded = legacy['flutter.onboarded'];
      if (legacyOnboarded == true) {
        _cachedOnboarded = true;
        _writeConfigKey('onboarded', true);
        if (!data.containsKey('engine') && legacy['flutter.engine'] is int) {
          final idx = legacy['flutter.engine'] as int;
          if (idx >= 0 && idx < EngineType.values.length) {
            _cachedEngine = EngineType.values[idx];
            _writeConfigKey('engine', idx);
          }
        }
        return true;
      }
    }

    _cachedOnboarded = false;
    return false;
  }

  static Future<bool> isOnboarded() async => isOnboardedSync();

  static Future<void> setOnboarded(bool value) async {
    _cachedOnboarded = value;
    await _writeConfigKey('onboarded', value);
  }

  static EngineType getEngineSync() {
    if (isAndroid) return EngineType.powerful;
    if (_cachedEngine != null) return _cachedEngine!;
    final data = _readConfigSync();
    final val = data['engine'];
    if (val is int && val >= 0 && val < EngineType.values.length) {
      _cachedEngine = EngineType.values[val];
      return _cachedEngine!;
    }
    final legacy = _readLegacySharedPrefsSync();
    final legacyEngine = legacy?['flutter.engine'];
    if (legacyEngine is int &&
        legacyEngine >= 0 &&
        legacyEngine < EngineType.values.length) {
      _cachedEngine = EngineType.values[legacyEngine];
      _writeConfigKey('engine', legacyEngine);
      return _cachedEngine!;
    }
    _cachedEngine = EngineType.powerful;
    return _cachedEngine!;
  }

  static Future<EngineType> getEngine() async => getEngineSync();

  static Future<void> setEngine(EngineType engine) async {
    _cachedEngine = engine;
    await _writeConfigKey('engine', engine.index);
  }

  // ── FFmpeg build type (GPL / LGPL, Desktop only) ───────────────

  static Future<FfmpegBuildType> getFfmpegBuildType() async {
    if (_cachedFfmpegBuild != null) return _cachedFfmpegBuild!;
    final val = _readConfigSync()['ffmpegBuild'];
    if (val is int && val >= 0 && val < FfmpegBuildType.values.length) {
      _cachedFfmpegBuild = FfmpegBuildType.values[val];
      return _cachedFfmpegBuild!;
    }
    _cachedFfmpegBuild = FfmpegBuildType.gpl;
    return _cachedFfmpegBuild!;
  }

  static Future<void> setFfmpegBuildType(FfmpegBuildType buildType) async {
    _cachedFfmpegBuild = buildType;
    await _writeConfigKey('ffmpegBuild', buildType.index);
  }

  // ── Android Preferences (DPI, ZIP bundle, Hardware accel) ──────

  static int getPdfRenderDpiSync() {
    final val = _readConfigSync()['pdfRenderDpi'];
    if (val is int && (val == 150 || val == 200 || val == 300)) return val;
    return 200;
  }

  static Future<void> setPdfRenderDpi(int dpi) =>
      _writeConfigKey('pdfRenderDpi', dpi);

  static bool getPdfBundleZipSync() {
    final val = _readConfigSync()['pdfBundleZip'];
    return val is bool ? val : false;
  }

  static Future<void> setPdfBundleZip(bool value) =>
      _writeConfigKey('pdfBundleZip', value);

  static bool getHardwareAccelSync() {
    final val = _readConfigSync()['hardwareAccel'];
    return val is bool ? val : true;
  }

  static Future<void> setHardwareAccel(bool value) =>
      _writeConfigKey('hardwareAccel', value);

  // ── Feature support matrix ──────────────────────────────────────

  static bool supportsImages(EngineType e) => true;
  static bool supportsData(EngineType e) => true;
  static bool supportsPdf(EngineType e) => true;

  static bool supportsVideo(EngineType e) {
    if (isAndroid) return true;
    return e == EngineType.powerful || e == EngineType.manual;
  }

  static bool supportsAudio(EngineType e) => supportsVideo(e);

  static bool supportsDesktopDocs(EngineType e) {
    if (isAndroid) return false;
    return e == EngineType.powerful || e == EngineType.manual;
  }

  // ── Dynamic tool availability checks ───────────────────────────
  static Future<bool> hasFfmpeg() async {
    if (isAndroid) return false;
    final path = await ToolResolver.findExecutable('ffmpeg');
    return path != null;
  }

  static Future<bool> hasLibreOffice() async {
    if (isAndroid) return false;
    final path = await ToolResolver.findExecutable('soffice');
    return path != null;
  }

  static Future<bool> hasCalibre() async {
    if (isAndroid) return false;
    final path = await ToolResolver.findExecutable('ebook-convert');
    return path != null;
  }
}
