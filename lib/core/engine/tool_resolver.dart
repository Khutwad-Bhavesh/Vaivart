import 'dart:io';
import 'package:path/path.dart' as p;
import '../services/android_bridge.dart';
import 'engine_config.dart';

/// Status report model for conversion engines and native tools.
class ToolStatus {
  final String name;
  final bool isInstalled;
  final String? path;
  final String category;

  const ToolStatus({
    required this.name,
    required this.isInstalled,
    this.path,
    required this.category,
  });
}

class ToolResolver {
  static final Map<String, String?> _cache = {};

  /// Get the app's dedicated local binary storage directory (~/.local/share/vaivart/bin)
  static Future<Directory> getAppBinDir() async {
    final binDir = Directory(
        p.join(EngineConfig.homeDir, '.local', 'share', 'vaivart', 'bin'));
    if (!await binDir.exists()) {
      await binDir.create(recursive: true);
    }
    return binDir;
  }

  /// Locate an executable by checking local app bin dir, standard system locations, and system PATH
  static Future<String?> findExecutable(
    String name, {
    List<String>? candidates,
  }) async {
    if (Platform.isAndroid) return null;
    if (_cache.containsKey(name)) {
      return _cache[name];
    }

    final isWin = Platform.isWindows;
    final exeName = isWin && !name.endsWith('.exe') ? '$name.exe' : name;

    // 1. Check local app bin directory
    try {
      final binDir = await getAppBinDir();
      final localFile = File(p.join(binDir.path, exeName));
      if (await localFile.exists()) {
        _cache[name] = localFile.path;
        return localFile.path;
      }
    } catch (_) {}

    // 2. Check explicitly provided candidate paths
    final explicitCandidates = candidates ?? _getDefaultCandidates(name);
    for (final candidatePath in explicitCandidates) {
      final file = File(candidatePath);
      if (await file.exists()) {
        _cache[name] = file.path;
        return file.path;
      }
    }

    // 3. Check system PATH via 'where' or 'which'
    try {
      final checkCmd = isWin ? 'where' : 'which';
      final result = await Process.run(checkCmd, [name]);
      if (result.exitCode == 0) {
        final resolved = result.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .firstWhere((line) => line.isNotEmpty, orElse: () => '');
        if (resolved.isNotEmpty && await File(resolved).exists()) {
          _cache[name] = resolved;
          return resolved;
        }
      }
    } catch (_) {}

    _cache[name] = null;
    return null;
  }

  /// Default search candidates per platform
  static List<String> _getDefaultCandidates(String name) {
    final isWin = Platform.isWindows;
    final isMac = Platform.isMacOS;
    final winGetLinks = isWin && Platform.environment['LOCALAPPDATA'] != null
        ? p.join(
            Platform.environment['LOCALAPPDATA']!,
            'Microsoft',
            'WinGet',
            'Links',
            name.endsWith('.exe') ? name : '$name.exe',
          )
        : null;

    final list = <String>[];
    if (winGetLinks != null) {
      list.add(winGetLinks);
    }

    switch (name) {
      case 'soffice':
      case 'libreoffice':
        if (isWin) {
          list.addAll(const [
            r'C:\Program Files\LibreOffice\program\soffice.exe',
            r'C:\Program Files (x86)\LibreOffice\program\soffice.exe',
          ]);
        } else if (isMac) {
          list.addAll(const [
            '/Applications/LibreOffice.app/Contents/MacOS/soffice',
            '/opt/homebrew/bin/soffice',
          ]);
        } else {
          list.addAll(const [
            '/usr/bin/libreoffice',
            '/usr/bin/soffice',
            '/usr/lib/libreoffice/program/soffice',
            '/usr/local/bin/soffice',
          ]);
        }
        return list;
      case 'ffmpeg':
        if (isWin) {
          list.addAll(const [
            r'C:\Program Files\ffmpeg\bin\ffmpeg.exe',
            r'C:\ffmpeg\bin\ffmpeg.exe',
          ]);
        } else if (isMac) {
          list.addAll(const [
            '/opt/homebrew/bin/ffmpeg',
            '/usr/local/bin/ffmpeg',
          ]);
        } else {
          list.addAll(const [
            '/usr/bin/ffmpeg',
            '/usr/local/bin/ffmpeg',
          ]);
        }
        return list;
      case 'ebook-convert':
        if (isWin) {
          list.add(r'C:\Program Files\Calibre2\ebook-convert.exe');
        } else if (isMac) {
          list.addAll(const [
            '/Applications/calibre.app/Contents/MacOS/ebook-convert',
            '/opt/homebrew/bin/ebook-convert',
          ]);
        } else {
          list.addAll(const [
            '/usr/bin/ebook-convert',
            '/usr/local/bin/ebook-convert',
          ]);
        }
        return list;
      default:
        return list;
    }
  }

  /// Check health status of all conversion tools concurrently
  static Future<List<ToolStatus>> checkAllTools({bool? isAndroidOverride}) async {
    if (isAndroidOverride ?? Platform.isAndroid) {
      final caps = await AndroidBridge.refreshCapabilities() ??
          AndroidBridge.capabilities ??
          const AndroidCapabilities();
      final hasAudioJni = caps.audioEncoders.contains('LAME');
      return [
        ToolStatus(
          name: 'Media3 Transformer',
          isInstalled: true,
          path: caps.h264Hw
              ? 'Hardware H.264${caps.hevcHw ? "/HEVC" : ""}'
              : 'Device MediaCodec',
          category: 'Video & Merge',
        ),
        ToolStatus(
          name: 'Native Audio (JNI)',
          isInstalled: hasAudioJni,
          path: hasAudioJni ? caps.audioEncoders : 'MediaCodec only',
          category: 'MP3 / FLAC / M4A / WAV',
        ),
        ToolStatus(
          name: 'ImageDecoder',
          isInstalled: caps.sdkInt == 0 || caps.sdkInt >= 28,
          path: 'Android API ${caps.sdkInt > 0 ? caps.sdkInt : "28+"}',
          category: 'HEIC / WebP / Images',
        ),
        const ToolStatus(
          name: 'PdfRenderer',
          isInstalled: true,
          path: 'Android SDK',
          category: 'Multi-page PDF to Image',
        ),
        const ToolStatus(
          name: 'WebView PDF',
          isInstalled: true,
          path: 'Android System WebView',
          category: 'HTML to PDF',
        ),
      ];
    }

    const tools = [
      ('ffmpeg', 'Video & Audio'),
      ('soffice', 'Documents & PDFs'),
      ('ebook-convert', 'EPUB / E-books'),
      ('heif-convert', 'HEIC Images'),
      ('rsvg-convert', 'SVG Vector Images'),
    ];

    return Future.wait(tools.map((entry) async {
      final (name, category) = entry;
      final path = await findExecutable(name);
      return ToolStatus(
        name: name == 'soffice' ? 'libreoffice' : name,
        isInstalled: path != null,
        path: path,
        category: category,
      );
    }));
  }

  /// Cross-platform folder/file launcher
  static Future<bool> openFolder(String path, {String? fileNameHint}) async {
    try {
      if (Platform.isAndroid) {
        return await AndroidBridge.openOutput(path, fileNameHint: fileNameHint);
      } else if (Platform.isWindows) {
        await Process.start('explorer.exe', [path],
            mode: ProcessStartMode.detached);
        return true;
      } else if (Platform.isMacOS) {
        await Process.start('open', [path], mode: ProcessStartMode.detached);
        return true;
      } else {
        await Process.start('xdg-open', [path],
            mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {
      return false;
    }
  }

  /// Clear path resolution cache
  static void clearCache() {
    _cache.clear();
  }
}

extension ToolStatusListExtension on List<ToolStatus> {
  bool get hasFfmpeg => any((t) => t.name == 'ffmpeg' && t.isInstalled);
  bool get hasLibreOffice => any(
      (t) => (t.name == 'libreoffice' || t.name == 'soffice') && t.isInstalled);
  bool get hasAnyConverter => any((t) => t.isInstalled);
  List<ToolStatus> get installedTools => where((t) => t.isInstalled).toList();
}
