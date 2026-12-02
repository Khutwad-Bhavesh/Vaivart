// || श्री ||

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/engine/tool_resolver.dart';
import 'package:vaivart/core/services/android_bridge.dart';
import 'package:vaivart/core/services/history_service.dart';
import 'package:vaivart/core/services/memory_optimizer.dart';
import 'package:vaivart/core/services/output_service.dart';
import '../models/conversion_job.dart';
import 'audio_converter.dart';
import 'data_converter.dart';
import 'document_converter.dart';
import 'image_converter.dart';
import 'pdf_converter.dart';
import 'video_converter.dart';

/// Central routing engine that inspects conversion jobs and dispatches to appropriate specialized converters.
class ConverterDispatcher {
  static const _videoFormats = {
    'mp4',
    'avi',
    'mkv',
    'mov',
    'webm',
    'flv',
    'wmv',
    '3gp',
    'vob',
    'mts',
    'm2ts',
    'ts',
    'divx',
    'asf',
    'recordly',
  };
  static const _audioFormats = {
    'mp3',
    'wav',
    'ogg',
    'flac',
    'aac',
    'm4a',
    'wma',
    'aiff',
    'opus',
    'amr',
    'ac3',
    'au',
    'snd',
    'dts',
    'ra',
    'ram',
  };
  static const _imageFormats = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'tiff',
    'tif',
    'gif',
    'ico',
    'heic',
    'tga',
    'psd',
    'pnm',
    'pbm',
    'pgm',
    'ppm',
    'exr',
    'pvr',
    'cur',
    'res',
    'tres',
  };
  static const _audioTargets = {
    'MP3',
    'WAV',
    'OGG',
    'FLAC',
    'AAC',
    'M4A',
    'WMA',
    'AIFF',
    'OPUS',
    'AMR',
    'AC3',
    'AU',
    'DTS',
    'RA',
  };

  static String _engineRequiredMessage(String label) {
    return Platform.isAndroid
        ? '$label requires the Powerful engine.\nChange engine in Settings.'
        : '$label requires Powerful or Manual engine.\nChange engine in Settings.';
  }

  static Future<String> run(
    ConversionJob job, {
    void Function(int pid)? onProcessPid,
  }) async {
    final outputDir = await OutputService.getOutputDir();
    final ext = job.extension.toLowerCase();
    final target = (job.targetFormat ?? '').toUpperCase();
    final engine = await EngineConfig.getEngine();
    final baseName = p.basenameWithoutExtension(job.sourcePath);

    try {
      String outPath;

      // ── Same Format (Copy) ───────────────────────────────────────
      if (ext == target.toLowerCase()) {
        outPath = p.join(outputDir, '$baseName.$ext');
        if (p.absolute(job.sourcePath) != p.absolute(outPath)) {
          await File(job.sourcePath).copy(outPath);
        }
      }

      // ── Video ────────────────────────────────────────────────────
      else if (_videoFormats.contains(ext)) {
        if (_audioTargets.contains(target)) {
          if (!EngineConfig.supportsVideo(engine)) {
            throw Exception(_engineRequiredMessage('Audio extraction'));
          }
          outPath = await VideoConverter.extractAudio(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
            onProcessPid: onProcessPid,
          );
        } else {
          if (!EngineConfig.supportsVideo(engine)) {
            throw Exception(_engineRequiredMessage('Video conversion'));
          }
          outPath = await VideoConverter.convert(
            sourcePath: job.sourcePath,
            targetFormat: target,
            resolution: job.resolution,
            outputDir: outputDir,
            onProcessPid: onProcessPid,
          );
        }
      }

      // ── Audio ────────────────────────────────────────────────────
      else if (_audioFormats.contains(ext)) {
        if (!EngineConfig.supportsAudio(engine)) {
          throw Exception(_engineRequiredMessage('Audio conversion'));
        }
        outPath = await AudioConverter.convert(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
          onProcessPid: onProcessPid,
        );
      }

      // ── Desktop Office Docs → PDF ────────────────────────────────
      else if (ext == 'docx' && target == 'PDF') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'DOCX → PDF is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage('DOCX → PDF'));
        }
        outPath = await DocumentConverter.docxToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'pptx' || ext == 'ppt') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'PPTX → PDF is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage('PPTX → PDF'));
        }
        outPath = await DocumentConverter.pptxToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'epub') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'EPUB → PDF is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage('EPUB → PDF'));
        }
        outPath = await DocumentConverter.epubToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'rtf' || ext == 'odt' || ext == 'odp') {
        final label = '${ext.toUpperCase()} → PDF';
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? '$label is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage(label));
        }
        outPath = await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      }

      // ── Images ───────────────────────────────────────────────────
      else if (_imageFormats.contains(ext)) {
        if (ext == 'heic') {
          outPath = await ImageConverter.heicToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          );
        } else if (ext == 'tres') {
          outPath = await ImageConverter.tresToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          );
        } else if (ext == 'res') {
          outPath = await ImageConverter.resToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          );
        } else if (target == 'PDF') {
          outPath = await PdfConverter.imageToPdf(
            imagePaths: [job.sourcePath],
            outputDir: outputDir,
            baseName: baseName,
          );
        } else {
          outPath = await ImageConverter.convert(
            sourcePath: job.sourcePath,
            targetFormat: target,
            resolution: job.resolution,
            outputDir: outputDir,
          );
        }
      }

      // ── SVG ──────────────────────────────────────────────────────
      else if (ext == 'svg') {
        outPath = await ImageConverter.svgToImage(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
        );
      }

      // ── Data: CSV ────────────────────────────────────────────────
      else if (ext == 'csv') {
        switch (target) {
          case 'XLSX':
            outPath = await DataConverter.csvToXlsx(
                sourcePath: job.sourcePath, outputDir: outputDir);
          case 'JSON':
            outPath = await DataConverter.csvToJson(
                sourcePath: job.sourcePath, outputDir: outputDir);
          case 'TSV':
            outPath = await DataConverter.csvToTsv(
                sourcePath: job.sourcePath, outputDir: outputDir);
          case 'PDF':
            outPath = await DataConverter.csvToPdf(
                sourcePath: job.sourcePath, outputDir: outputDir);
          default:
            throw Exception('Unsupported CSV target: $target');
        }
      }

      // ── Data: XLSX ───────────────────────────────────────────────
      else if (ext == 'xlsx') {
        switch (target) {
          case 'CSV':
            outPath = await DataConverter.xlsxToCsv(
                sourcePath: job.sourcePath, outputDir: outputDir);
          case 'JSON':
            outPath = await DataConverter.xlsxToJson(
                sourcePath: job.sourcePath, outputDir: outputDir);
          default:
            throw Exception('Unsupported XLSX target: $target');
        }
      }

      // ── Data: TSV ────────────────────────────────────────────────
      else if (ext == 'tsv') {
        outPath = await DataConverter.tsvToCsv(
            sourcePath: job.sourcePath, outputDir: outputDir);
      }

      // ── Data: JSON ───────────────────────────────────────────────
      else if (ext == 'json') {
        switch (target) {
          case 'CSV':
            outPath = await DataConverter.jsonToCsv(
                sourcePath: job.sourcePath, outputDir: outputDir);
          case 'PDF':
            outPath = await DocumentConverter.jsonToPdf(
                sourcePath: job.sourcePath, outputDir: outputDir);
          default:
            throw Exception('Unsupported JSON target: $target');
        }
      }

      // ── Data: ODS ────────────────────────────────────────────────
      else if (ext == 'ods') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'ODS conversion is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage('ODS conversion'));
        }
        outPath = await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
          targetFormat: target.toLowerCase(),
        );
      }

      // ── Documents (pure Dart) ────────────────────────────────────
      else if (ext == 'txt' || ext == 'xml' || ext == 'yaml' || ext == 'yml' || ext == 'log') {
        outPath = await DocumentConverter.txtToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'md' || ext == 'markdown') {
        outPath = await DocumentConverter.mdToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'html' || ext == 'htm') {
        if (Platform.isAndroid || !EngineConfig.supportsDesktopDocs(engine)) {
          outPath = await DocumentConverter.htmlToPdfDart(
            sourcePath: job.sourcePath,
            outputDir: outputDir,
          );
        } else {
          outPath = await DocumentConverter.htmlToPdf(
            sourcePath: job.sourcePath,
            outputDir: outputDir,
          );
        }
      }

      // ── Legacy Documents (LibreOffice / DjVu) ────────────────────
      else if (ext == 'ps' || ext == 'xps' || ext == 'oxps') {
        final label = '${ext.toUpperCase()} → PDF';
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? '$label is not supported on Android.\nUse the desktop app for this conversion.'
              : _engineRequiredMessage(label));
        }
        outPath = await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'djvu' || ext == 'djv') {
        if (Platform.isAndroid) {
          throw Exception(
              'DjVu → PDF is not supported on Android.\nUse the desktop app for this conversion.');
        }
        final ddjvu = await ToolResolver.findExecutable('ddjvu');
        if (ddjvu == null) {
          throw Exception(
              'ddjvu not found. Please install DjVuLibre or check your PATH in Settings.');
        }
        outPath = p.join(outputDir, '$baseName.pdf');
        final result = await Process.run(ddjvu, [
          '-format=pdf',
          job.sourcePath,
          outPath,
        ]);
        if (result.exitCode != 0) {
          throw Exception('ddjvu error: ${result.stderr}');
        }
      }

      // ── PDF → DOCX / MD / Image ──────────────────────────────────
      else if (ext == 'pdf' && target == 'DOCX') {
        if (Platform.isAndroid) {
          throw Exception(
              'PDF → DOCX is not supported on Android.\nUse the desktop app for this conversion.');
        }
        outPath = await DocumentConverter.pdfToDocx(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'pdf' && (target == 'MD' || target == 'MARKDOWN')) {
        if (Platform.isAndroid) {
          throw Exception(
              'PDF → MD is not supported on Android.\nUse the desktop app for this conversion.');
        }
        outPath = await DocumentConverter.pdfToMd(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        );
      } else if (ext == 'pdf' && _imageFormats.contains(target.toLowerCase())) {
        outPath = await PdfConverter.pdfToImage(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
        );
      } else {
        throw Exception('Unsupported conversion: $ext → $target');
      }

      if (Platform.isAndroid) {
        await AndroidBridge.exportToDownloads(outPath);
      }

      await HistoryService.addEntry(HistoryEntry(
        fileName: job.fileName,
        fromFormat: ext.toUpperCase(),
        toFormat: target,
        outputPath: outPath,
        convertedAt: DateTime.now(),
        success: true,
      ));

      return outPath;
    } finally {
      MemoryOptimizer.trim();
    }
  }
}
