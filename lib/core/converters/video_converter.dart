import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import '../engine/tool_resolver.dart';
import '../services/android_bridge.dart';
import '../services/memory_optimizer.dart';
import 'ffmpeg_process_runner.dart';

String? _extractRecordlyVideoIsolate(String sourcePath, String tempDirPath) {
  final input = InputFileStream(sourcePath);
  try {
    final archive = ZipDecoder().decodeBuffer(input);
    for (final archiveFile in archive) {
      if (!archiveFile.isFile) continue;
      final name = archiveFile.name.toLowerCase();
      if (name.endsWith('.webm') ||
          name.endsWith('.mp4') ||
          name.endsWith('.mkv') ||
          name.endsWith('.h264') ||
          name.endsWith('.mov') ||
          name.endsWith('.avi')) {
        final extractedPath = p.join(tempDirPath, p.basename(archiveFile.name));
        final outStream = OutputFileStream(extractedPath);
        try {
          archiveFile.writeContent(outStream);
        } finally {
          outStream.closeSync();
        }
        return extractedPath;
      }
    }
  } finally {
    input.closeSync();
  }
  return null;
}

/// Handles video format conversions, resolution scaling, GIF generation, and audio stream extraction.
class VideoConverter {
  static Future<String> convert({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
    String? resolution,
    String? jobId,
    void Function(int pid)? onProcessPid,
  }) async {
    final unpacked = await _unpackRecordlyWithCleanup(sourcePath);
    try {
      final actualSourcePath = unpacked.$1;
      final baseName = p.basenameWithoutExtension(sourcePath);
      final outPath =
          p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');

      if (Platform.isAndroid) {
        return await AndroidBridge.convertMedia(
          jobId: jobId ?? 'video_${DateTime.now().microsecondsSinceEpoch}',
          sourcePath: actualSourcePath,
          outPath: outPath,
          targetFormat: targetFormat.toUpperCase(),
          resolution: resolution,
        );
      }

      final args = _buildArgs(
        sourcePath: actualSourcePath,
        outPath: outPath,
        targetFormat: targetFormat.toUpperCase(),
        resolution: resolution,
      );

      await _runFfmpeg(args, 'ffmpeg error', onProcessPid: onProcessPid);
      return outPath;
    } finally {
      _deleteTempDir(unpacked.$2);
    }
  }

  static Future<void> _runFfmpeg(
    List<String> args,
    String errorPrefix, {
    void Function(int pid)? onProcessPid,
  }) async {
    final ffmpegPath = await ToolResolver.findExecutable('ffmpeg');
    if (ffmpegPath == null) {
      throw Exception(
          'ffmpeg not found. Please install ffmpeg or check Settings.');
    }
    await FfmpegProcessRunner.run(
      ffmpegPath: ffmpegPath,
      args: args,
      errorPrefix: errorPrefix,
      onPid: onProcessPid,
    );
  }

  static String? _getScaleFilter(String? resolution) {
    if (resolution == null || resolution.toLowerCase() == 'original') {
      return null;
    }
    switch (resolution.toLowerCase()) {
      case '4k':
      case '2160p':
        return 'scale=3840:-2';
      case '1080p':
        return 'scale=1920:-2';
      case '720p':
        return 'scale=1280:-2';
      case '480p':
        return 'scale=854:-2';
      case '360p':
        return 'scale=640:-2';
      case '240p':
        return 'scale=426:-2';
      default:
        if (resolution.contains('x')) {
          final parts = resolution.split('x');
          if (parts.length == 2) {
            final w = int.tryParse(parts[0]);
            final h = int.tryParse(parts[1]);
            if (w != null && h != null) {
              return 'scale=$w:$h';
            }
          }
        }
        return null;
    }
  }

  static List<String> _buildArgs({
    required String sourcePath,
    required String outPath,
    required String targetFormat,
    String? resolution,
  }) {
    final scaleFilter = _getScaleFilter(resolution);
    final base = ['-i', sourcePath, '-y'];

    if (scaleFilter != null && targetFormat != 'GIF' && targetFormat != '3GP') {
      base.addAll(['-vf', scaleFilter]);
    }

    switch (targetFormat) {
      case 'MP4':
        return [...base, '-c:v', 'libx264', '-c:a', 'aac', outPath];
      case 'AVI':
        return [...base, '-c:v', 'libxvid', '-c:a', 'mp3', outPath];
      case 'MKV':
        return [...base, '-c:v', 'libx264', '-c:a', 'aac', outPath];
      case 'GIF':
        final width = switch (resolution?.toLowerCase()) {
          '1080p' => '1080',
          '720p' => '720',
          '360p' => '360',
          '240p' => '240',
          _ => '480',
        };
        return [
          '-i',
          sourcePath,
          '-y',
          '-vf',
          'fps=10,scale=$width:-1:flags=lanczos,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse',
          '-loop',
          '0',
          outPath,
        ];
      case 'WEBM':
        return [
          ...base,
          '-c:v',
          'libvpx-vp9',
          '-c:a',
          'libopus',
          '-b:v',
          '2M',
          outPath
        ];
      case 'MOV':
        return [...base, '-c:v', 'libx264', '-c:a', 'aac', outPath];
      case 'FLV':
        return [
          ...base,
          '-c:v',
          'libx264',
          '-c:a',
          'aac',
          '-f',
          'flv',
          outPath
        ];
      case 'WMV':
        return [...base, '-c:v', 'wmv2', '-c:a', 'wmav2', outPath];
      case '3GP':
        final size = switch (resolution?.toLowerCase()) {
          '240p' => '176x144',
          _ => '352x288',
        };
        return [...base, '-c:v', 'h263', '-c:a', 'aac', '-s', size, outPath];
      case 'VOB':
        return [
          ...base,
          '-c:v',
          'mpeg2video',
          '-c:a',
          'mp2',
          '-f',
          'vob',
          outPath
        ];
      case 'MTS':
      case 'M2TS':
        return [
          ...base,
          '-c:v',
          'libx264',
          '-c:a',
          'aac',
          '-f',
          'mpegts',
          outPath
        ];
      case 'TS':
        return [
          ...base,
          '-c:v',
          'libx264',
          '-c:a',
          'aac',
          '-f',
          'mpegts',
          outPath
        ];
      case 'ASF':
        return [...base, '-c:v', 'wmv2', '-c:a', 'wmav2', '-f', 'asf', outPath];
      default:
        return [...base, outPath];
    }
  }

  static Future<String> extractAudio({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
    String? jobId,
    void Function(int pid)? onProcessPid,
  }) async {
    final unpacked = await _unpackRecordlyWithCleanup(sourcePath);
    try {
      final baseName = p.basenameWithoutExtension(sourcePath);
      final outPath =
          p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');

      if (Platform.isAndroid) {
        return await AndroidBridge.convertMedia(
          jobId: jobId ?? 'extract_${DateTime.now().microsecondsSinceEpoch}',
          sourcePath: unpacked.$1,
          outPath: outPath,
          targetFormat: targetFormat.toUpperCase(),
        );
      }

      final args = ['-i', unpacked.$1, '-y', '-vn', outPath];

      await _runFfmpeg(args, 'ffmpeg extract audio error',
          onProcessPid: onProcessPid);
      return outPath;
    } finally {
      _deleteTempDir(unpacked.$2);
    }
  }

  static Future<String> mergeVideos({
    required List<String> sourcePaths,
    required String outputDir,
    String? jobId,
    void Function(int pid)? onProcessPid,
  }) async {
    if (sourcePaths.length < 2) {
      throw Exception('Need at least 2 videos to merge');
    }

    if (Platform.isAndroid) {
      final outPath = p.join(
          outputDir, 'merged_video_${DateTime.now().millisecondsSinceEpoch}.mp4');
      try {
        return await AndroidBridge.mergeVideos(
          jobId: jobId ?? 'video_merge',
          sourcePaths: sourcePaths,
          outPath: outPath,
        );
      } finally {
        MemoryOptimizer.trim(force: true);
      }
    }

    final tempDir = Directory.systemTemp.createTempSync('vaivart_video_merge');
    try {
      final listFile = File(p.join(tempDir.path, 'list.txt'));
      final lines = sourcePaths.map((path) {
        final normalized =
            Platform.isWindows ? path.replaceAll('\\', '/') : path;
        return "file '${normalized.replaceAll("'", "'\\''")}'";
      });
      listFile.writeAsStringSync(lines.join('\n'));

      final outPath = p.join(
          outputDir, 'merged_video_${DateTime.now().millisecondsSinceEpoch}.mp4');

      final args = [
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        listFile.path,
        '-c',
        'copy',
        '-y',
        outPath
      ];

      await _runFfmpeg(args, 'ffmpeg merge error', onProcessPid: onProcessPid);
      if (Platform.isAndroid) {
        await AndroidBridge.exportToDownloads(outPath);
      }
      return outPath;
    } finally {
      _deleteTempDir(tempDir);
      MemoryOptimizer.trim(force: true);
    }
  }

  static Future<String> unpackRecordlyIfNeeded(String sourcePath) async {
    final result = await _unpackRecordlyWithCleanup(sourcePath);
    return result.$1;
  }

  static Future<(String, Directory?)> _unpackRecordlyWithCleanup(
      String sourcePath) async {
    if (p.extension(sourcePath).toLowerCase() != '.recordly') {
      return (sourcePath, null);
    }

    final file = File(sourcePath);
    if (!await file.exists()) return (sourcePath, null);

    try {
      final raf = file.openSync(mode: FileMode.read);
      final header = raf.readSync(4);
      raf.closeSync();

      // Check for ZIP magic bytes: PK\x03\x04
      if (header.length == 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          header[2] == 0x03 &&
          header[3] == 0x04) {
        final tempDir =
            await Directory.systemTemp.createTemp('recordly_unpack_');
        final extractedPath = await Isolate.run(
            () => _extractRecordlyVideoIsolate(sourcePath, tempDir.path));
        if (extractedPath != null) {
          return (extractedPath, tempDir);
        }
        _deleteTempDir(tempDir);
      }
    } catch (_) {
      // Fallback to direct file path
    }

    return (sourcePath, null);
  }

  static void _deleteTempDir(Directory? dir) {
    if (dir == null) return;
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}
