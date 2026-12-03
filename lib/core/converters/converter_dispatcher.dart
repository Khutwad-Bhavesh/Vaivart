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
    'm4v',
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
    return '$label requires Powerful or Manual engine.\nChange engine in Settings.';
  }

  static Future<String> run(
    ConversionJob job, {
    void Function(int pid)? onProcessPid,
    void Function(AndroidExportResult exported)? onExported,
  }) async {
    final outputDir = await OutputService.getOutputDir();
    final ext = job.extension.toLowerCase();
    final target = (job.targetFormat ?? '').toUpperCase();
    final engine = await EngineConfig.getEngine();
    final baseName = p.basenameWithoutExtension(job.sourcePath);

    if (Platform.isAndroid && AndroidBridge.safUri == null) {
      final hasPerm = await AndroidBridge.ensureLegacyWritePermission();
      if (!hasPerm) {
        throw Exception(
            'Storage permission is required on Android 9 to save into Downloads/Vaivart.');
      }
    }

    try {
      final stagedOutputs = <String>[];

      // ── Same Format (Copy) ───────────────────────────────────────
      if (ext == target.toLowerCase()) {
        final outPath = p.join(outputDir, '$baseName.$ext');
        if (p.absolute(job.sourcePath) != p.absolute(outPath)) {
          await File(job.sourcePath).copy(outPath);
        }
        stagedOutputs.add(outPath);
      }

      // ── Video ────────────────────────────────────────────────────
      else if (_videoFormats.contains(ext)) {
        if (_audioTargets.contains(target)) {
          if (!EngineConfig.supportsVideo(engine)) {
            throw Exception(_engineRequiredMessage('Audio extraction'));
          }
          stagedOutputs.add(await VideoConverter.extractAudio(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
            jobId: job.id,
            onProcessPid: onProcessPid,
          ));
        } else {
          if (!EngineConfig.supportsVideo(engine)) {
            throw Exception(_engineRequiredMessage('Video conversion'));
          }
          stagedOutputs.add(await VideoConverter.convert(
            sourcePath: job.sourcePath,
            targetFormat: target,
            resolution: job.resolution,
            outputDir: outputDir,
            jobId: job.id,
            onProcessPid: onProcessPid,
          ));
        }
      }

      // ── Audio ────────────────────────────────────────────────────
      else if (_audioFormats.contains(ext)) {
        if (!EngineConfig.supportsAudio(engine)) {
          throw Exception(_engineRequiredMessage('Audio conversion'));
        }
        stagedOutputs.add(await AudioConverter.convert(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
          jobId: job.id,
          onProcessPid: onProcessPid,
        ));
      }

      // ── Desktop Office Docs → PDF ────────────────────────────────
      else if (ext == 'docx' && target == 'PDF') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'DOCX → PDF is only available on Vaivart Desktop.'
              : _engineRequiredMessage('DOCX → PDF'));
        }
        stagedOutputs.add(await DocumentConverter.docxToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'pptx' || ext == 'ppt') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'PPTX → PDF is only available on Vaivart Desktop.'
              : _engineRequiredMessage('PPTX → PDF'));
        }
        stagedOutputs.add(await DocumentConverter.pptxToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'epub') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'EPUB → PDF is only available on Vaivart Desktop.'
              : _engineRequiredMessage('EPUB → PDF'));
        }
        stagedOutputs.add(await DocumentConverter.epubToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'rtf' || ext == 'odt' || ext == 'odp') {
        final label = '${ext.toUpperCase()} → PDF';
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? '$label is only available on Vaivart Desktop.'
              : _engineRequiredMessage(label));
        }
        stagedOutputs.add(await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      }

      // ── Images ───────────────────────────────────────────────────
      else if (_imageFormats.contains(ext)) {
        if (ext == 'heic') {
          stagedOutputs.add(await ImageConverter.heicToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          ));
        } else if (ext == 'tres') {
          stagedOutputs.add(await ImageConverter.tresToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          ));
        } else if (ext == 'res') {
          stagedOutputs.add(await ImageConverter.resToImage(
            sourcePath: job.sourcePath,
            targetFormat: target,
            outputDir: outputDir,
          ));
        } else if (target == 'PDF') {
          stagedOutputs.add(await PdfConverter.imageToPdf(
            imagePaths: [job.sourcePath],
            outputDir: outputDir,
            baseName: baseName,
          ));
        } else {
          stagedOutputs.add(await ImageConverter.convert(
            sourcePath: job.sourcePath,
            targetFormat: target,
            resolution: job.resolution,
            outputDir: outputDir,
          ));
        }
      }

      // ── SVG ──────────────────────────────────────────────────────
      else if (ext == 'svg') {
        stagedOutputs.add(await ImageConverter.svgToImage(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
          resolution: job.resolution,
        ));
      }

      // ── Data: CSV ────────────────────────────────────────────────
      else if (ext == 'csv') {
        switch (target) {
          case 'XLSX':
            stagedOutputs.add(await DataConverter.csvToXlsx(
                sourcePath: job.sourcePath, outputDir: outputDir));
          case 'JSON':
            stagedOutputs.add(await DataConverter.csvToJson(
                sourcePath: job.sourcePath, outputDir: outputDir));
          case 'TSV':
            stagedOutputs.add(await DataConverter.csvToTsv(
                sourcePath: job.sourcePath, outputDir: outputDir));
          case 'PDF':
            stagedOutputs.add(await DataConverter.csvToPdf(
                sourcePath: job.sourcePath, outputDir: outputDir));
          default:
            throw Exception('Unsupported CSV target: $target');
        }
      }

      // ── Data: XLSX ───────────────────────────────────────────────
      else if (ext == 'xlsx') {
        switch (target) {
          case 'CSV':
            stagedOutputs.add(await DataConverter.xlsxToCsv(
                sourcePath: job.sourcePath, outputDir: outputDir));
          case 'JSON':
            stagedOutputs.add(await DataConverter.xlsxToJson(
                sourcePath: job.sourcePath, outputDir: outputDir));
          default:
            throw Exception('Unsupported XLSX target: $target');
        }
      }

      // ── Data: TSV ────────────────────────────────────────────────
      else if (ext == 'tsv') {
        stagedOutputs.add(await DataConverter.tsvToCsv(
            sourcePath: job.sourcePath, outputDir: outputDir));
      }

      // ── Data: JSON ───────────────────────────────────────────────
      else if (ext == 'json') {
        switch (target) {
          case 'CSV':
            stagedOutputs.add(await DataConverter.jsonToCsv(
                sourcePath: job.sourcePath, outputDir: outputDir));
          case 'PDF':
            stagedOutputs.add(await DocumentConverter.jsonToPdf(
                sourcePath: job.sourcePath, outputDir: outputDir));
          default:
            throw Exception('Unsupported JSON target: $target');
        }
      }

      // ── Data: ODS ────────────────────────────────────────────────
      else if (ext == 'ods') {
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? 'ODS conversion is only available on Vaivart Desktop.'
              : _engineRequiredMessage('ODS conversion'));
        }
        stagedOutputs.add(await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
          targetFormat: target.toLowerCase(),
        ));
      }

      // ── Documents (pure Dart + WebView HTML on Android) ──────────
      else if (ext == 'txt' ||
          ext == 'xml' ||
          ext == 'yaml' ||
          ext == 'yml' ||
          ext == 'log') {
        stagedOutputs.add(await DocumentConverter.txtToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'md' || ext == 'markdown') {
        stagedOutputs.add(await DocumentConverter.mdToPdf(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'html' || ext == 'htm') {
        if (Platform.isAndroid) {
          final outPath = p.join(outputDir, '$baseName.pdf');
          try {
            stagedOutputs.add(await AndroidBridge.renderHtmlToPdf(
              sourcePath: job.sourcePath,
              outPath: outPath,
            ));
          } catch (_) {
            stagedOutputs.add(await DocumentConverter.htmlToPdfDart(
              sourcePath: job.sourcePath,
              outputDir: outputDir,
            ));
          }
        } else if (!EngineConfig.supportsDesktopDocs(engine)) {
          stagedOutputs.add(await DocumentConverter.htmlToPdfDart(
            sourcePath: job.sourcePath,
            outputDir: outputDir,
          ));
        } else {
          stagedOutputs.add(await DocumentConverter.htmlToPdf(
            sourcePath: job.sourcePath,
            outputDir: outputDir,
          ));
        }
      }

      // ── Legacy Documents (LibreOffice / DjVu) ────────────────────
      else if (ext == 'ps' || ext == 'xps' || ext == 'oxps') {
        final label = '${ext.toUpperCase()} → PDF';
        if (!EngineConfig.supportsDesktopDocs(engine)) {
          throw Exception(Platform.isAndroid
              ? '$label is only available on Vaivart Desktop.'
              : _engineRequiredMessage(label));
        }
        stagedOutputs.add(await DocumentConverter.convertWithLibreOffice(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'djvu' || ext == 'djv') {
        if (Platform.isAndroid) {
          throw Exception(
              'DjVu → PDF is only available on Vaivart Desktop.');
        }
        final ddjvu = await ToolResolver.findExecutable('ddjvu');
        if (ddjvu == null) {
          throw Exception(
              'ddjvu not found. Please install DjVuLibre or check your PATH in Settings.');
        }
        final outPath = p.join(outputDir, '$baseName.pdf');
        final result = await Process.run(ddjvu, [
          '-format=pdf',
          job.sourcePath,
          outPath,
        ]);
        if (result.exitCode != 0) {
          throw Exception('ddjvu error: ${result.stderr}');
        }
        stagedOutputs.add(outPath);
      }

      // ── PDF → DOCX / MD / TXT / Image ────────────────────────────
      else if (ext == 'pdf' && target == 'DOCX') {
        if (Platform.isAndroid) {
          throw Exception(
              'PDF → DOCX is only available on Vaivart Desktop.');
        }
        stagedOutputs.add(await DocumentConverter.pdfToDocx(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'pdf' && (target == 'MD' || target == 'MARKDOWN')) {
        stagedOutputs.add(await DocumentConverter.pdfToMd(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'pdf' && target == 'TXT') {
        stagedOutputs.add(await DocumentConverter.pdfToTxt(
          sourcePath: job.sourcePath,
          outputDir: outputDir,
        ));
      } else if (ext == 'pdf' && _imageFormats.contains(target.toLowerCase())) {
        stagedOutputs.addAll(await PdfConverter.pdfToImages(
          sourcePath: job.sourcePath,
          targetFormat: target,
          outputDir: outputDir,
          jobId: job.id,
        ));
      } else {
        throw Exception('Unsupported conversion: $ext → $target');
      }

      if (stagedOutputs.isEmpty) {
        throw Exception('No output produced for ${job.fileName}');
      }

      if (Platform.isAndroid) {
        AndroidExportResult? primaryExport;
        for (final stagedPath in stagedOutputs) {
          final exported = await AndroidBridge.exportToOutput(
            stagingPath: stagedPath,
          );
          if (exported != null) {
            primaryExport ??= exported;
            await HistoryService.addEntry(HistoryEntry(
              fileName: exported.fileName.isNotEmpty
                  ? exported.fileName
                  : job.fileName,
              fromFormat: ext.toUpperCase(),
              toFormat: target,
              outputPath: exported.displayPath,
              displayPath: exported.displayPath,
              contentUri: exported.contentUri,
              convertedAt: DateTime.now(),
              success: true,
            ));
          }
        }
        if (primaryExport != null) {
          onExported?.call(primaryExport);
          return primaryExport.displayPath;
        }
      }

      final primaryOut = stagedOutputs.first;
      await HistoryService.addEntry(HistoryEntry(
        fileName: job.fileName,
        fromFormat: ext.toUpperCase(),
        toFormat: target,
        outputPath: primaryOut,
        convertedAt: DateTime.now(),
        success: true,
      ));

      return primaryOut;
    } finally {
      MemoryOptimizer.trim();
    }
  }
}
