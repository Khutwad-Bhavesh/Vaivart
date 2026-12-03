import 'dart:io';
import 'dart:isolate';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path/path.dart' as p;
import '../engine/engine_config.dart';
import '../engine/tool_resolver.dart';
import '../services/android_bridge.dart';

Future<String> _imageToPdfIsolate(
    List<String> imagePaths, String outPath) async {
  final pdf = pw.Document();

  for (final imgPath in imagePaths) {
    final bytes = File(imgPath).readAsBytesSync();
    final image = pw.MemoryImage(bytes);
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(16),
      build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
    ));
  }

  File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
  return outPath;
}

/// Performs PDF document generation from image sequences and multi-page rendering.
class PdfConverter {
  static Future<String> imageToPdf({
    required List<String> imagePaths,
    required String outputDir,
    required String baseName,
  }) async {
    final outPath = p.join(outputDir, '$baseName.pdf');

    if (Platform.isAndroid) {
      final tempDir = await Directory.systemTemp.createTemp('vaivart_img_pdf_');
      try {
        final prepared = <String>[];
        for (int i = 0; i < imagePaths.length; i++) {
          final normPath = p.join(tempDir.path, 'img_$i.img');
          await AndroidBridge.prepareImageForPdf(
            sourcePath: imagePaths[i],
            outPath: normPath,
            maxDimension: 2400,
          );
          prepared.add(normPath);
        }
        return await Isolate.run(() => _imageToPdfIsolate(prepared, outPath));
      } finally {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }

    final pathsCopy = List<String>.of(imagePaths);
    return Isolate.run(() => _imageToPdfIsolate(pathsCopy, outPath));
  }

  static Future<String> pdfToImage({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
    String? jobId,
  }) async {
    final outputs = await pdfToImages(
      sourcePath: sourcePath,
      targetFormat: targetFormat,
      outputDir: outputDir,
      jobId: jobId,
    );
    return outputs.first;
  }

  static Future<List<String>> pdfToImages({
    required String sourcePath,
    required String targetFormat,
    required String outputDir,
    String? jobId,
    List<int>? pages,
    bool? bundleZip,
    int? dpi,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final tf = targetFormat.toLowerCase();

    if (Platform.isAndroid) {
      if (tf != 'jpg' && tf != 'jpeg' && tf != 'png' && tf != 'webp') {
        throw Exception('Unsupported Android PDF to Image target: $targetFormat');
      }
      final resolvedDpi = dpi ?? EngineConfig.getPdfRenderDpiSync();
      final resolvedZip = bundleZip ?? EngineConfig.getPdfBundleZipSync();
      final outputs = await AndroidBridge.renderPdfPages(
        jobId: jobId ?? 'pdf_render_${DateTime.now().microsecondsSinceEpoch}',
        sourcePath: sourcePath,
        outDir: outputDir,
        baseName: baseName,
        format: tf,
        dpi: resolvedDpi,
        pages: pages,
        bundleZip: resolvedZip,
      );
      if (outputs.isEmpty) {
        throw Exception('No PDF pages were rendered.');
      }
      return outputs;
    }

    final String device;
    if (tf == 'jpg' || tf == 'jpeg') {
      device = 'jpeg';
    } else if (tf == 'png') {
      device = 'png16m';
    } else if (tf == 'bmp') {
      device = 'bmp16m';
    } else if (tf == 'tiff' || tf == 'tif') {
      device = 'tiff24nc';
    } else {
      throw Exception('Unsupported PDF to Image target: $targetFormat');
    }

    final outPath = p.join(outputDir, '$baseName.$tf');

    if (Platform.isAndroid) {
      if (tf == 'jpg' || tf == 'jpeg' || tf == 'png') {
        await AndroidBridge.renderPdfFirstPage(
          sourcePath: sourcePath,
          outPath: outPath,
          format: tf,
        );
        return outPath;
      }
      final tempDir = await Directory.systemTemp.createTemp('vaivart_pdf_img_');
      try {
        final tempPng = p.join(tempDir.path, '$baseName.png');
        await AndroidBridge.renderPdfFirstPage(
          sourcePath: sourcePath,
          outPath: tempPng,
          format: 'png',
        );
        return await ImageConverter.convert(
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

    final gs = await ToolResolver.findExecutable('gs') ??
        await ToolResolver.findExecutable('gswin64c') ??
        await ToolResolver.findExecutable('gswin32c');

    if (gs == null) {
      throw Exception(
          'Ghostscript (gs) is required for PDF to Image conversion.');
    }

    final result = await Process.run(gs, [
      '-dSAFER',
      '-dBATCH',
      '-dNOPAUSE',
      '-sDEVICE=$device',
      '-r300',
      '-dFirstPage=1',
      '-dLastPage=1',
      '-sOutputFile=$outPath',
      sourcePath,
    ]);

    if (result.exitCode != 0) {
      throw Exception('Ghostscript error: ${result.stderr}');
    }

    return [outPath];
  }
}
