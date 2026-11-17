import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../engine/tool_resolver.dart';
import '../services/android_bridge.dart';

Future<R> compute<Q, R>(FutureOr<R> Function(Q message) callback, Q message) {
  return Isolate.run(() => callback(message));
}

img.Image _decodeImageFile(String sourcePath, String errorMessage) {
  final bytes = File(sourcePath).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw Exception(errorMessage);
  return decoded;
}

List<int> _encodeImage(img.Image decoded, String targetFormat) {
  switch (targetFormat.toUpperCase()) {
    case 'JPG':
    case 'JPEG':
    case 'WEBP':
      return img.encodeJpg(decoded, quality: 95);
    case 'PNG':
      return img.encodePng(decoded);
    case 'BMP':
      return img.encodeBmp(decoded);
    case 'TIFF':
    case 'TIF':
      return img.encodeTiff(decoded);
    case 'GIF':
      return img.encodeGif(decoded);
    case 'TGA':
      return img.encodeTga(decoded);
    case 'ICO':
      return img.encodeIco(decoded);
    case 'CUR':
      return img.encodeCur(decoded);
    case 'PVR':
      return img.encodePvr(decoded);
    default:
      throw Exception('Unsupported format: $targetFormat');
  }
}

Map<String, dynamic> _convertIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final targetFormat = args['targetFormat'] as String;
  final resolution = args['resolution'] as String?;
  final outPath = args['outPath'] as String;

  var decoded = _decodeImageFile(sourcePath, 'Could not decode image');

  if (resolution != null && resolution.toLowerCase() != 'original') {
    if (resolution.contains('x')) {
      final parts = resolution.split('x');
      final w = int.tryParse(parts[0]);
      final h = int.tryParse(parts[1]);
      if (w != null && h != null && w > 0 && h > 0) {
        decoded = img.copyResize(decoded, width: w, height: h);
      }
    }
  }

  final encoded = _encodeImage(decoded, targetFormat);
  File(outPath).writeAsBytesSync(encoded, flush: true);
  return {'outPath': outPath};
}

Map<String, dynamic> _imageToTresIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final outPath = args['outPath'] as String;

  final decoded =
      _decodeImageFile(sourcePath, 'Could not decode image for TRES conversion');
  final width = decoded.width;
  final height = decoded.height;

  final raf = File(outPath).openSync(mode: FileMode.write);
  try {
    raf.writeStringSync(
        '[gd_resource type="Image" format=3]\n\n[resource]\ndata = {\n"data": PackedByteArray(');

    final chunk = StringBuffer();
    bool first = true;
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final pixel = decoded.getPixel(x, y);
        if (!first) chunk.write(', ');
        first = false;
        chunk
          ..write(pixel.r.toInt())
          ..write(', ')
          ..write(pixel.g.toInt())
          ..write(', ')
          ..write(pixel.b.toInt())
          ..write(', ')
          ..write(pixel.a.toInt());
        if (chunk.length >= 32768) {
          raf.writeStringSync(chunk.toString());
          chunk.clear();
        }
      }
    }
    if (chunk.isNotEmpty) {
      raf.writeStringSync(chunk.toString());
      chunk.clear();
    }

    raf.writeStringSync(
        '),\n"format": "RGBA8",\n"height": $height,\n"mipmaps": false,\n"width": $width\n}\n');
  } finally {
    raf.closeSync();
  }

  return {'outPath': outPath};
}

Map<String, dynamic> _tresToImageIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final targetFormat = args['targetFormat'] as String;
  final outPath = args['outPath'] as String;

  final content = File(sourcePath).readAsStringSync();
  final widthMatch = RegExp(r'"width":\s*(\d+)').firstMatch(content);
  final heightMatch = RegExp(r'"height":\s*(\d+)').firstMatch(content);
  final bytesMatch = RegExp(r'PackedByteArray\(([^)]*)\)').firstMatch(content);

  if (widthMatch == null || heightMatch == null || bytesMatch == null) {
    throw Exception('Invalid or unsupported .tres image resource format');
  }

  final width = int.parse(widthMatch.group(1)!);
  final height = int.parse(heightMatch.group(1)!);
  final rawBytesStr = bytesMatch.group(1)!;
  final decoded = img.Image(width: width, height: height, numChannels: 4);

  final numMatches = RegExp(r'\d+').allMatches(rawBytesStr).iterator;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (!numMatches.moveNext()) break;
      final r = int.parse(numMatches.current.group(0)!);
      if (!numMatches.moveNext()) break;
      final g = int.parse(numMatches.current.group(0)!);
      if (!numMatches.moveNext()) break;
      final b = int.parse(numMatches.current.group(0)!);
      if (!numMatches.moveNext()) break;
      final a = int.parse(numMatches.current.group(0)!);
      decoded.setPixelRgba(x, y, r, g, b, a);
    }
  }

  final encoded = _encodeImage(decoded, targetFormat);
  File(outPath).writeAsBytesSync(encoded, flush: true);
  return {'outPath': outPath};
}

Map<String, dynamic> _imageToResIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final outPath = args['outPath'] as String;

  final decoded =
      _decodeImageFile(sourcePath, 'Could not decode image for RES conversion');
  final width = decoded.width;
  final height = decoded.height;

  final outBytes = Uint8List(16 + width * height * 4);
  outBytes[0] = 0x52;
  outBytes[1] = 0x45;
  outBytes[2] = 0x53;
  outBytes[3] = 0x31;
  final headerView = ByteData.sublistView(outBytes, 0, 16);
  headerView.setUint32(4, width, Endian.big);
  headerView.setUint32(8, height, Endian.big);
  headerView.setUint32(12, 4, Endian.big);

  int offset = 16;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final pixel = decoded.getPixel(x, y);
      outBytes[offset++] = pixel.r.toInt();
      outBytes[offset++] = pixel.g.toInt();
      outBytes[offset++] = pixel.b.toInt();
      outBytes[offset++] = pixel.a.toInt();
    }
  }

  File(outPath).writeAsBytesSync(outBytes, flush: true);
  return {'outPath': outPath};
}

Map<String, dynamic> _resToImageIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final targetFormat = args['targetFormat'] as String;
  final outPath = args['outPath'] as String;

  final bytes = File(sourcePath).readAsBytesSync();
  if (bytes.length < 16) {
    throw Exception('Invalid .res image file: file too short');
  }

  img.Image? decoded;
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x45 &&
      bytes[2] == 0x53 &&
      bytes[3] == 0x31) {
    final width =
        (bytes[4] << 24) | (bytes[5] << 16) | (bytes[6] << 8) | bytes[7];
    final height =
        (bytes[8] << 24) | (bytes[9] << 16) | (bytes[10] << 8) | bytes[11];
    decoded = img.Image(width: width, height: height, numChannels: 4);
    int offset = 16;
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        if (offset + 3 < bytes.length) {
          decoded.setPixelRgba(
            x,
            y,
            bytes[offset++],
            bytes[offset++],
            bytes[offset++],
            bytes[offset++],
          );
        }
      }
    }
  } else {
    decoded = img.decodeImage(bytes);
    if (decoded == null) throw Exception('Unrecognized .res image format');
  }

  final encoded = _encodeImage(decoded, targetFormat);
  File(outPath).writeAsBytesSync(encoded, flush: true);
  return {'outPath': outPath};
}

/// Handles image conversions utilizing background isolates for compute and memory optimization.
class ImageConverter {
  static Future<String> convert({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
    String? resolution,
  }) async {
    final tf = targetFormat.toUpperCase();
    if (tf == 'TRES') {
      return imageToTres(sourcePath: sourcePath, outputDir: outputDir);
    } else if (tf == 'RES') {
      return imageToRes(sourcePath: sourcePath, outputDir: outputDir);
    }

    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath =
        p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');

    await compute(_convertIsolate, {
      'sourcePath': sourcePath,
      'targetFormat': targetFormat,
      'resolution': resolution,
      'outPath': outPath,
    });

    return outPath;
  }

  static Future<String> imageToTres({
    required String sourcePath,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.tres');
    await compute(
        _imageToTresIsolate, {'sourcePath': sourcePath, 'outPath': outPath});
    return outPath;
  }

  static Future<String> tresToImage({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath =
        p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');
    await compute(_tresToImageIsolate, {
      'sourcePath': sourcePath,
      'targetFormat': targetFormat,
      'outPath': outPath,
    });
    return outPath;
  }

  static Future<String> imageToRes({
    required String sourcePath,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.res');
    await compute(
        _imageToResIsolate, {'sourcePath': sourcePath, 'outPath': outPath});
    return outPath;
  }

  static Future<String> resToImage({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath =
        p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');
    await compute(_resToImageIsolate, {
      'sourcePath': sourcePath,
      'targetFormat': targetFormat,
      'outPath': outPath,
    });
    return outPath;
  }

  static Future<String> heicToImage({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final tf = targetFormat.toLowerCase();
    final outPath = p.join(outputDir, '$baseName.$tf');

    if (Platform.isAndroid) {
      if (tf == 'jpg' || tf == 'jpeg' || tf == 'png' || tf == 'webp') {
        await AndroidBridge.decodeHeicToImage(
          sourcePath: sourcePath,
          outPath: outPath,
          format: tf,
        );
        return outPath;
      }
      final tempDir = await Directory.systemTemp.createTemp('vaivart_heic_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        await AndroidBridge.decodeHeicToImage(
          sourcePath: sourcePath,
          outPath: tempPng,
          format: 'png',
        );
        return await convert(
          sourcePath: tempPng,
          targetFormat: targetFormat,
          outputDir: outputDir,
        );
      } finally {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }

    final binPath = await ToolResolver.findExecutable('heif-convert');
    if (binPath == null) {
      throw Exception('heif-convert not found. Please install libheif tools.');
    }
    final result = await Process.run(binPath, [sourcePath, outPath]);
    if (result.exitCode != 0) {
      throw Exception('heif-convert error: ${result.stderr}');
    }
    return outPath;
  }

  static Future<String> svgToImage({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
  }) async {
    if (Platform.isAndroid) {
      throw Exception(
          'SVG conversion is only supported on desktop (requires librsvg).');
    }
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath =
        p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');
    final binPath = await ToolResolver.findExecutable('rsvg-convert');
    if (binPath == null) {
      throw Exception('rsvg-convert not found. Please install librsvg.');
    }
    final result = await Process.run(
        binPath, ['-f', targetFormat.toLowerCase(), '-o', outPath, sourcePath]);
    if (result.exitCode != 0) {
      throw Exception('rsvg-convert error: ${result.stderr}');
    }
    return outPath;
  }
}
