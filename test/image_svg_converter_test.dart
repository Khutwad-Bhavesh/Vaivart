import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:vaivart/core/converters/converter_dispatcher.dart';
import 'package:vaivart/core/converters/image_converter.dart';
import 'package:vaivart/core/converters/svg_vectorizer.dart';
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/models/conversion_job.dart';
import 'package:vaivart/core/services/history_service.dart';
import 'package:vaivart/core/services/output_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('vaivart_svg_test_');
    EngineConfig.configDirOverride = tempDir.path;
    HistoryService.historyDirOverride = tempDir.path;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    await EngineConfig.setEngine(EngineType.lightweight);
    await OutputService.setOutputDir(tempDir.path);
  });

  tearDown(() async {
    EngineConfig.configDirOverride = null;
    HistoryService.historyDirOverride = null;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('JPEG/Image to SVG target matrix', () {
    test('includes SVG for jpg and jpeg on both Desktop and Android', () {
      final jpgDesktop =
          ConversionJob.formatsForExtension('jpg', isAndroidOverride: false);
      final jpegDesktop =
          ConversionJob.formatsForExtension('jpeg', isAndroidOverride: false);
      final jpgAndroid =
          ConversionJob.formatsForExtension('jpg', isAndroidOverride: true);
      final jpegAndroid =
          ConversionJob.formatsForExtension('jpeg', isAndroidOverride: true);

      expect(jpgDesktop, contains('SVG'));
      expect(jpegDesktop, contains('SVG'));
      expect(jpgAndroid, contains('SVG'));
      expect(jpegAndroid, contains('SVG'));
      expect(identical(jpgDesktop, jpegDesktop), isTrue);
    });
  });

  group('JPEG/Image to SVG vectorization', () {
    test('converts .jpeg via ConverterDispatcher with shapes and holes',
        () async {
      // 120x80 white background with a blue ring (has a white hole!) and red diagonal triangle
      final image = img.Image(width: 120, height: 80, numChannels: 3);
      img.fill(image, color: img.ColorRgb8(255, 255, 255));

      for (int y = 0; y < 80; y++) {
        for (int x = 0; x < 120; x++) {
          final dx = x - 35;
          final dy = y - 40;
          final dist2 = dx * dx + dy * dy;
          if (dist2 <= 20 * 20 && dist2 >= 10 * 10) {
            image.setPixelRgb(x, y, 20, 90, 220);
          } else if (x > 70 && y > 15 && (x - 70) > (y - 15)) {
            image.setPixelRgb(x, y, 220, 40, 40);
          }
        }
      }

      final jpegPath = p.join(tempDir.path, 'shapes_sample.jpeg');
      await File(jpegPath).writeAsBytes(img.encodeJpg(image, quality: 98));

      final job = ConversionJob.fromFile(jpegPath).copyWith(targetFormat: 'SVG');
      final outPath = await ConverterDispatcher.run(job);

      expect(p.extension(outPath).toLowerCase(), '.svg');
      final outFile = File(outPath);
      expect(outFile.existsSync(), isTrue);

      final svg = await outFile.readAsString();
      expect(svg, contains('<svg xmlns="http://www.w3.org/2000/svg"'));
      expect(svg, contains('width="120" height="80"'));
      expect(svg, contains('viewBox="0 0 120 80"'));
      expect(svg, contains('<rect '));
      expect(svg, contains('<path '));
      expect(svg, contains('fill-rule="evenodd"'));
    });

    test('converts solid-color .jpg without unnecessary paths', () async {
      final image = img.Image(width: 32, height: 24, numChannels: 3);
      img.fill(image, color: img.ColorRgb8(0, 128, 128));
      final jpgPath = p.join(tempDir.path, 'solid.jpg');
      await File(jpgPath).writeAsBytes(img.encodeJpg(image, quality: 95));

      final outPath = await ImageConverter.convert(
        sourcePath: jpgPath,
        targetFormat: 'SVG',
        outputDir: tempDir.path,
      );

      final svg = await File(outPath).readAsString();
      expect(svg, contains('width="32" height="24"'));
      expect(svg, contains('<rect width="32" height="24" fill="#'));
      expect(svg, isNot(contains('<path ')));
    });

    test('handles checkerboard diagonal saddles and touching holes cleanly',
        () {
      // 4x4 checkerboard pattern containing both island saddles and hole saddles
      final image = img.Image(width: 4, height: 4, numChannels: 3);
      for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
          final isEven = (x + y).isEven;
          image.setPixelRgb(
            x,
            y,
            isEven ? 0 : 255,
            isEven ? 0 : 255,
            isEven ? 0 : 255,
          );
        }
      }

      final svg = SvgVectorizer.rasterToSvg(image);
      expect(svg, contains('viewBox="0 0 4 4"'));
      expect(svg, contains('<path '));
      expect(svg, contains('Z"/>'));
    });

    test('handles 1-channel grayscale images without color channel corruption',
        () {
      final gray = img.Image(width: 16, height: 16, numChannels: 1);
      for (int y = 0; y < 16; y++) {
        for (int x = 0; x < 16; x++) {
          gray.setPixelR(x, y, x < 8 ? 200 : 50);
        }
      }

      final svg = SvgVectorizer.rasterToSvg(gray);
      // Equal R=G=B gray hex (#c8c8c8 = 200, #323232 = 50), not red-only
      expect(svg, contains('#c8c8c8'));
      expect(svg, contains('#323232'));
    });

    test('downscales large noisy gradient JPEG for tracing and honors resolution',
        () async {
      final large = img.Image(width: 640, height: 480, numChannels: 3);
      for (int y = 0; y < 480; y++) {
        for (int x = 0; x < 640; x++) {
          final r = ((x / 640) * 255).round();
          final g = ((y / 480) * 255).round();
          final b = ((math.sin(x * 0.03) * 0.5 + 0.5) * 255).round();
          large.setPixelRgb(x, y, r, g, b);
        }
      }

      final jpgPath = p.join(tempDir.path, 'gradient.jpg');
      await File(jpgPath).writeAsBytes(img.encodeJpg(large, quality: 90));

      final outPath = await ImageConverter.convert(
        sourcePath: jpgPath,
        targetFormat: 'SVG',
        outputDir: tempDir.path,
        resolution: '1280x720',
      );

      final svg = await File(outPath).readAsString();
      expect(svg, contains('width="1280" height="720"'));
      expect(svg, contains('viewBox="0 0 320 240"'));
      expect(svg, contains('preserveAspectRatio="none"'));
      expect(svg, contains('<path '));
    });

    test('preserves transparency when converting transparent PNG to SVG', () {
      final png = img.Image(width: 20, height: 20, numChannels: 4);
      // Center opaque square, transparent border
      for (int y = 5; y < 15; y++) {
        for (int x = 5; x < 15; x++) {
          png.setPixelRgba(x, y, 255, 0, 0, 255);
        }
      }

      final svg = SvgVectorizer.rasterToSvg(png);
      expect(svg, isNot(contains('<rect width="20" height="20"')));
      expect(svg, contains('fill="#ff0000"'));
      expect(svg, contains('<path '));
    });
  });
}
