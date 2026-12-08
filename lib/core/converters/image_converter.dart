import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../engine/engine_config.dart';
import '../engine/tool_resolver.dart';
import '../services/android_bridge.dart';
import 'pdf_converter.dart';
import 'svg_rasterizer.dart';
import 'svg_vectorizer.dart';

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
    case 'WEBP':
      throw Exception(
          'Pure-Dart WebP encoding is unavailable; use Android native encoder or desktop ffmpeg/cwebp.');
    default:
      throw Exception('Unsupported format: $targetFormat');
  }
}

(int?, int?) _parseResolution(String? resolution) {
  if (resolution == null || resolution.toLowerCase() == 'original') {
    return (null, null);
  }
  if (resolution.contains('x')) {
    final parts = resolution.split('x');
    if (parts.length == 2) {
      final w = int.tryParse(parts[0]);
      final h = int.tryParse(parts[1]);
      if (w != null && h != null && w > 0 && h > 0) {
        return (w, h);
      }
    }
  }
  return (null, null);
}

Map<String, dynamic> _convertIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final targetFormat = args['targetFormat'] as String;
  final resolution = args['resolution'] as String?;
  final outPath = args['outPath'] as String;

  var decoded = _decodeImageFile(sourcePath, 'Could not decode image');

  final (w, h) = _parseResolution(resolution);
  if (w != null && h != null) {
    decoded = img.copyResize(decoded, width: w, height: h);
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

Map<String, dynamic> _imageToSvgIsolate(Map<String, dynamic> args) {
  final sourcePath = args['sourcePath'] as String;
  final outPath = args['outPath'] as String;
  final width = args['width'] as int?;
  final height = args['height'] as int?;

  final bytes = File(sourcePath).readAsBytesSync();
  final svg = SvgVectorizer.rasterBytesToSvg(
    bytes,
    targetWidth: width,
    targetHeight: height,
  );
  File(outPath).writeAsStringSync(svg, flush: true);
  return {'outPath': outPath};
}

/// Handles image conversions utilizing Android native ImageDecoder/Bitmap (for
/// real WebP, HEIC, EXIF, and low-RAM subsampling) and background isolates.
class ImageConverter {
  static const _androidNativeSources = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'gif',
    'heic',
  };
  static const _androidNativeTargets = {'JPG', 'JPEG', 'PNG', 'WEBP', 'BMP'};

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
    } else if (tf == 'SVG') {
      return imageToSvg(
        sourcePath: sourcePath,
        outputDir: outputDir,
        resolution: resolution,
      );
    } else if (tf == 'PDF') {
      return PdfConverter.imageToPdf(
        imagePaths: [sourcePath],
        outputDir: outputDir,
        baseName: p.basenameWithoutExtension(sourcePath),
      );
    }

    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath =
        p.join(outputDir, '$baseName.${targetFormat.toLowerCase()}');
    final srcExt = p.extension(sourcePath).replaceFirst('.', '').toLowerCase();

    if (Platform.isAndroid &&
        _androidNativeSources.contains(srcExt) &&
        _androidNativeTargets.contains(tf)) {
      final (w, h) = _parseResolution(resolution);
      return await AndroidBridge.decodeAndConvertImage(
        sourcePath: sourcePath,
        outPath: outPath,
        targetFormat: tf,
        targetWidth: w,
        targetHeight: h,
      );
    }

    if (Platform.isAndroid && tf == 'WEBP') {
      final tempDir = await Directory.systemTemp.createTemp('vaivart_webp_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        await compute(_convertIsolate, {
          'sourcePath': sourcePath,
          'targetFormat': 'PNG',
          'resolution': resolution,
          'outPath': tempPng,
        });
        return await AndroidBridge.decodeAndConvertImage(
          sourcePath: tempPng,
          outPath: outPath,
          targetFormat: 'WEBP',
        );
      } finally {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }

    if (!Platform.isAndroid && tf == 'WEBP') {
      final cwebp = await ToolResolver.findExecutable('cwebp');
      if (cwebp != null) {
        final res = await Process.run(cwebp, ['-q', '90', sourcePath, '-o', outPath]);
        if (res.exitCode == 0) return outPath;
      }
      final ffmpeg = await ToolResolver.findExecutable('ffmpeg');
      if (ffmpeg != null) {
        final res = await Process.run(ffmpeg, ['-i', sourcePath, '-y', outPath]);
        if (res.exitCode == 0) return outPath;
      }
    }

    await compute(_convertIsolate, {
      'sourcePath': sourcePath,
      'targetFormat': targetFormat,
      'resolution': resolution,
      'outPath': outPath,
    });

    return outPath;
  }

  /// Converts a raster image into a scalable vector graphics (`.svg`) file.
  static Future<String> imageToSvg({
    required String sourcePath,
    required String outputDir,
    String? resolution,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.svg');
    final srcExt = p.extension(sourcePath).replaceFirst('.', '').toLowerCase();
    final (w, h) = _parseResolution(resolution);

    Directory? tempDir;
    var effectiveSource = sourcePath;
    try {
      if (Platform.isAndroid && _androidNativeSources.contains(srcExt)) {
        tempDir = await Directory.systemTemp.createTemp('vaivart_svg_src_');
        final tempNorm = p.join(tempDir.path, '$baseName.img');
        effectiveSource = await AndroidBridge.prepareImageForPdf(
          sourcePath: sourcePath,
          outPath: tempNorm,
          maxDimension: 1024,
        );
      } else if (!Platform.isAndroid && w == null && h == null) {
        final engine = await EngineConfig.getEngine();
        if (engine != EngineType.lightweight) {
          final vtracer = await ToolResolver.findExecutable('vtracer');
          if (vtracer != null) {
            final res = await Process.run(
                vtracer, ['--input', sourcePath, '--output', outPath]);
            if (res.exitCode == 0 && await File(outPath).exists()) {
              return outPath;
            }
          }
        }
      }

      await compute(_imageToSvgIsolate, {
        'sourcePath': effectiveSource,
        'outPath': outPath,
        'width': w,
        'height': h,
      });
      return outPath;
    } finally {
      try {
        if (tempDir != null && tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    }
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
    final tf = targetFormat.toUpperCase();
    final outPath = p.join(outputDir, '$baseName.${tf.toLowerCase()}');

    if (Platform.isAndroid) {
      if (tf == 'PDF') {
        return PdfConverter.imageToPdf(
          imagePaths: [sourcePath],
          outputDir: outputDir,
          baseName: baseName,
        );
      }
      if (_androidNativeTargets.contains(tf)) {
        return await AndroidBridge.decodeAndConvertImage(
          sourcePath: sourcePath,
          outPath: outPath,
          targetFormat: tf,
        );
      }
      final tempDir = await Directory.systemTemp.createTemp('vaivart_heic_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        await AndroidBridge.decodeAndConvertImage(
          sourcePath: sourcePath,
          outPath: tempPng,
          targetFormat: 'PNG',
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
    if (tf != 'JPG' && tf != 'JPEG' && tf != 'PNG') {
      final tempDir = await Directory.systemTemp.createTemp('vaivart_heic_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        final result = await Process.run(binPath, [sourcePath, tempPng]);
        if (result.exitCode != 0) {
          throw Exception('heif-convert error: ${result.stderr}');
        }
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
    String? resolution,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final tf = targetFormat.toUpperCase();
    final outPath = p.join(outputDir, '$baseName.${tf.toLowerCase()}');

    if (Platform.isAndroid) {
      final svgXml = await File(sourcePath).readAsString();
      final (w, h) = _parseResolution(resolution);
      final pngBytes = await rasterizeSvgToPngBytes(
        svgXml,
        targetWidth: w,
        targetHeight: h,
        opaqueWhite: tf == 'JPG' || tf == 'JPEG',
      );
      if (tf == 'PNG') {
        await File(outPath).writeAsBytes(pngBytes, flush: true);
        return outPath;
      }
      final tempDir = await Directory.systemTemp.createTemp('vaivart_svg_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        await File(tempPng).writeAsBytes(pngBytes, flush: true);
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
