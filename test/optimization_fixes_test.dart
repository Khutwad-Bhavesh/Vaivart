import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:vaivart/core/converters/converter_dispatcher.dart';
import 'package:vaivart/core/converters/document_converter.dart';
import 'package:vaivart/core/converters/ffmpeg_process_runner.dart';
import 'package:vaivart/core/converters/image_converter.dart';
import 'package:vaivart/core/converters/pdf_converter.dart';
import 'package:vaivart/core/converters/pdf_tools_converter.dart';
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/models/conversion_job.dart';
import 'package:vaivart/core/services/history_service.dart';
import 'package:vaivart/core/services/memory_optimizer.dart';
import 'package:vaivart/core/services/output_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('vaivart_opt_test_');
    EngineConfig.configDirOverride = tempDir.path;
    HistoryService.historyDirOverride = tempDir.path;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
  });

  tearDown(() async {
    EngineConfig.configDirOverride = null;
    HistoryService.historyDirOverride = null;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('EngineConfig and OutputService persist unified settings without clobbering', () async {
    await EngineConfig.setEngine(EngineType.lightweight);
    await EngineConfig.setOnboarded(true);
    await OutputService.setOutputDir(tempDir.path);

    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();

    expect(await EngineConfig.getEngine(), EngineType.lightweight);
    expect(await EngineConfig.isOnboarded(), isTrue);
    expect(await OutputService.getOutputDir(), tempDir.path);
  });

  test('HistoryService reads both legacy double-encoded and new JSON entries', () async {
    final historyFile = File(p.join(tempDir.path, 'history.json'));
    final legacyItem = jsonEncode(HistoryEntry(
      fileName: 'legacy.png',
      fromFormat: 'PNG',
      toFormat: 'JPG',
      outputPath: '/tmp/legacy.jpg',
      convertedAt: DateTime(2026, 1, 1),
      success: true,
    ).toJson());
    await historyFile.writeAsString(jsonEncode([legacyItem]));

    await HistoryService.addEntry(HistoryEntry(
      fileName: 'modern.csv',
      fromFormat: 'CSV',
      toFormat: 'JSON',
      outputPath: '/tmp/modern.json',
      convertedAt: DateTime(2026, 1, 2),
      success: true,
    ));

    final entries = await HistoryService.getHistory();
    expect(entries.length, 2);
    expect(entries.first.fileName, 'modern.csv');
    expect(entries.last.fileName, 'legacy.png');
  });

  test('ConversionJob availableFormats reuses const lists without reallocating', () {
    final a = ConversionJob.fromFile('photo.png');
    final b = ConversionJob.fromFile('other.png');
    expect(identical(a.availableFormats, b.availableFormats), isTrue);
  });

  test('PdfToolsConverter.parseRanges clamps out-of-bounds ranges safely', () {
    final pages = PdfToolsConverter.parseRanges('1-999999999, 5-2, 0, 3', 4);
    expect(pages, equals([1, 2, 3, 4]));
  });

  test('Dotted filenames preserve full basename and do not leak temp files', () async {
    final outDir = Directory(p.join(tempDir.path, 'out'))..createSync();
    final srcDir = Directory(p.join(tempDir.path, 'src'))..createSync();
    await OutputService.setOutputDir(outDir.path);

    final htmlFile = File(p.join(srcDir.path, 'my.report.v2.html'));
    await htmlFile.writeAsString('<h1>Hello</h1><p>World</p>');
    final pdfOut = await DocumentConverter.htmlToPdfDart(
      sourcePath: htmlFile.path,
      outputDir: outDir.path,
    );
    expect(p.basename(pdfOut), 'my.report.v2.pdf');
    expect(File(pdfOut).existsSync(), isTrue);
    expect(srcDir.listSync().length, 1);

    final csvFile = File(p.join(srcDir.path, 'my.data.v2.csv'));
    await csvFile.writeAsString('a,b\n1,2\n');
    final dispatched = await ConverterDispatcher.run(
      ConversionJob.fromFile(csvFile.path).copyWith(targetFormat: 'JSON'),
    );
    expect(p.basename(dispatched), 'my.data.v2.json');
    expect(File(dispatched).existsSync(), isTrue);
  });

  test('ImageConverter convert, RES, and TRES roundtrip in isolates', () async {
    final image = img.Image(width: 4, height: 4, numChannels: 4);
    image.setPixelRgba(0, 0, 255, 10, 20, 255);
    final pngPath = p.join(tempDir.path, 'sample.png');
    await File(pngPath).writeAsBytes(img.encodePng(image));

    final tresPath = await ImageConverter.imageToTres(
      sourcePath: pngPath,
      outputDir: tempDir.path,
    );
    expect(File(tresPath).existsSync(), isTrue);
    final bmpFromTres = await ImageConverter.tresToImage(
      sourcePath: tresPath,
      targetFormat: 'BMP',
      outputDir: tempDir.path,
    );
    expect(File(bmpFromTres).existsSync(), isTrue);

    final resPath = await ImageConverter.imageToRes(
      sourcePath: pngPath,
      outputDir: tempDir.path,
    );
    expect(File(resPath).existsSync(), isTrue);
    final jpgFromRes = await ImageConverter.resToImage(
      sourcePath: resPath,
      targetFormat: 'JPG',
      outputDir: tempDir.path,
    );
    expect(File(jpgFromRes).existsSync(), isTrue);

    final pdfOut = await PdfConverter.imageToPdf(
      imagePaths: [pngPath],
      outputDir: tempDir.path,
      baseName: 'img_pdf',
    );
    expect(File(pdfOut).existsSync(), isTrue);
  });

  test('PdfToolsConverter merge and splitEveryN handle n <= 0 safely in isolates', () async {
    final doc1 = File(p.join(tempDir.path, 'one.txt'));
    final doc2 = File(p.join(tempDir.path, 'two.txt'));
    await doc1.writeAsString('Page One');
    await doc2.writeAsString('Page Two');

    final pdf1 = await DocumentConverter.txtToPdf(
      sourcePath: doc1.path,
      outputDir: tempDir.path,
    );
    final pdf2 = await DocumentConverter.txtToPdf(
      sourcePath: doc2.path,
      outputDir: tempDir.path,
    );

    final merged = await PdfToolsConverter.merge(
      sourcePaths: [pdf1, pdf2],
      outputDir: tempDir.path,
    );
    expect(File(merged).existsSync(), isTrue);

    final parts = await PdfToolsConverter.splitEveryN(
      sourcePath: merged,
      outputDir: tempDir.path,
      n: 0,
    );
    expect(parts.length, 2);
  });

  test('MemoryOptimizer.trim completes without throwing', () {
    expect(() => MemoryOptimizer.trim(force: true), returnsNormally);
  });

  test('FfmpegProcessRunner reports child PID in debug mode and cleans up', () async {
    int? reportedPid;
    final exe = Platform.isWindows ? 'cmd' : 'sh';
    final okArgs = Platform.isWindows ? ['/c', 'echo ok'] : ['-c', 'echo ok'];

    await FfmpegProcessRunner.run(
      ffmpegPath: exe,
      args: okArgs,
      errorPrefix: 'test process',
      onPid: (pid) => reportedPid = pid,
    );

    if (FfmpegProcessRunner.isDebugMode) {
      expect(reportedPid, isNotNull);
      expect(reportedPid!, greaterThan(0));
    }
    expect(FfmpegProcessRunner.activePids, isEmpty);

    int? failedPid;
    final failArgs = Platform.isWindows
        ? ['/c', 'echo fail 1>&2 && exit /b 2']
        : ['-c', 'echo fail >&2; exit 2'];

    Object? caught;
    try {
      await FfmpegProcessRunner.run(
        ffmpegPath: exe,
        args: failArgs,
        errorPrefix: 'test fail',
        onPid: (pid) => failedPid = pid,
      );
    } catch (e) {
      caught = e;
    }

    expect(caught, isNotNull);
    if (FfmpegProcessRunner.isDebugMode) {
      expect(failedPid, isNotNull);
      expect(caught.toString(), contains('pid: $failedPid'));
      expect(caught.toString(), contains('exitCode: 2'));
    }
    expect(FfmpegProcessRunner.activePids, isEmpty);

    FfmpegProcessRunner.debugOverride = true;
    expect(FfmpegProcessRunner.isDebugMode, isTrue);
    FfmpegProcessRunner.debugOverride = false;
  });
}
