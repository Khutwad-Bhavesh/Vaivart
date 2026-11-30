import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vaivart/app.dart';
import 'package:vaivart/core/converters/document_converter.dart';
import 'package:vaivart/core/converters/video_converter.dart';
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/models/conversion_job.dart';
import 'package:vaivart/core/services/android_bridge.dart';
import 'package:vaivart/core/services/conversion_queue_controller.dart';
import 'package:vaivart/core/services/history_service.dart';
import 'package:vaivart/core/services/output_service.dart';
import 'package:vaivart/features/onboarding/onboarding_screen.dart';
import 'package:vaivart/features/pdf_tools/merge/pdf_merge_screen.dart';
import 'package:vaivart/features/pdf_tools/split/pdf_split_screen.dart';
import 'package:vaivart/features/video_tools/merge/video_merge_screen.dart';
import 'package:vaivart/shared/widgets/app_sidebar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('vaivart_android_port_test_');
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    EngineConfig.configDirOverride = tempDir.path;
    HistoryService.historyDirOverride = tempDir.path;
  });

  tearDown(() {
    EngineConfig.configDirOverride = null;
    HistoryService.historyDirOverride = null;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('ConversionJob Android target matrix', () {
    test('hides desktop office/Calibre/DjVu formats on Android', () {
      for (final ext in [
        'docx',
        'doc',
        'pptx',
        'ppt',
        'epub',
        'rtf',
        'odt',
        'odp',
        'ods',
        'ps',
        'xps',
        'oxps',
        'djvu',
      ]) {
        expect(
          ConversionJob.formatsForExtension(ext, isAndroidOverride: true),
          isEmpty,
          reason: '$ext should be hidden on Android',
        );
      }

      final pdfTargets =
          ConversionJob.formatsForExtension('pdf', isAndroidOverride: true);
      expect(pdfTargets, containsAll(['PNG', 'JPG', 'WEBP', 'MD', 'TXT']));
      expect(pdfTargets, isNot(contains('DOCX')));
    });

    test('retains desktop office formats when not on Android', () {
      expect(
        ConversionJob.formatsForExtension('pdf', isAndroidOverride: false),
        contains('DOCX'),
      );
      expect(
        ConversionJob.formatsForExtension('docx', isAndroidOverride: false),
        contains('PDF'),
      );
    });

    test('gates OGG/OPUS targets on API 29+ vs API 28', () {
      final api29Video = ConversionJob.formatsForExtension(
        'mp4',
        isAndroidOverride: true,
        supportsOpusOggOverride: true,
      );
      expect(api29Video, containsAll(['MOV', 'WEBM', '3GP', 'GIF', 'MP3', 'FLAC', 'OPUS', 'OGG']));
      expect(api29Video, isNot(contains('MKV')));
      expect(api29Video, isNot(contains('MP4')));

      final api28Audio = ConversionJob.formatsForExtension(
        'mp3',
        isAndroidOverride: true,
        supportsOpusOggOverride: false,
      );
      expect(api28Audio, containsAll(['M4A', 'WAV', 'FLAC', 'AAC', 'AMR']));
      expect(api28Audio, isNot(contains('OPUS')));
      expect(api28Audio, isNot(contains('OGG')));
    });
  });

  group('HistoryEntry backwards compatibility', () {
    test('handles legacy entries and new Android URI/displayPath entries', () {
      final legacy = HistoryEntry.fromJson({
        'fileName': 'photo.png',
        'fromFormat': 'JPG',
        'toFormat': 'PNG',
        'outputPath': '/home/user/Downloads/photo.png',
        'convertedAt': '2026-01-01T10:00:00.000',
        'success': true,
      });
      expect(legacy.readableLocation, '/home/user/Downloads/photo.png');
      expect(legacy.openTarget, '/home/user/Downloads/photo.png');

      final androidEntry = HistoryEntry(
        fileName: 'clip.mp3',
        fromFormat: 'MP4',
        toFormat: 'MP3',
        outputPath: 'Downloads/Vaivart/clip.mp3',
        displayPath: 'Downloads/Vaivart/clip.mp3',
        contentUri: 'content://media/external/downloads/42',
        convertedAt: DateTime(2026, 2, 1),
        success: true,
      );
      final roundTrip = HistoryEntry.fromJson(androidEntry.toJson());
      expect(roundTrip.readableLocation, 'Downloads/Vaivart/clip.mp3');
      expect(roundTrip.openTarget, 'content://media/external/downloads/42');
    });
  });

  group('Documents & streaming archives', () {
    test('TXT/MD to PDF with Noto fonts produces extractable PDF via Syncfusion',
        () async {
      final txtFile = File(p.join(tempDir.path, 'unicode_sample.txt'));
      await txtFile.writeAsString(
        'Vaivart Unicode Check — 100% offline • नमस्ते\nSecond line preserved.',
      );

      final pdfPath = await DocumentConverter.txtToPdf(
        sourcePath: txtFile.path,
        outputDir: tempDir.path,
      );
      final pdfFile = File(pdfPath);
      expect(await pdfFile.exists(), isTrue);
      expect(await pdfFile.length(), greaterThan(1000));

      final extractedPath = await DocumentConverter.pdfToTxt(
        sourcePath: pdfPath,
        outputDir: tempDir.path,
      );
      final extracted = await File(extractedPath).readAsString();
      expect(extracted, contains('Vaivart Unicode Check'));
      expect(extracted, contains('Second line preserved'));
    });

    test('VideoConverter.unpackRecordlyIfNeeded extracts zipped .mp4 clip',
        () async {
      final payload = List<int>.generate(256, (i) => i % 256);
      final archive = Archive()
        ..addFile(ArchiveFile('meta.json', 2, '{}'.codeUnits))
        ..addFile(ArchiveFile('nested/screen.mp4', payload.length, payload));
      final zipBytes = ZipEncoder().encode(archive);
      final recordlyFile = File(p.join(tempDir.path, 'demo.recordly'));
      await recordlyFile.writeAsBytes(zipBytes!, flush: true);

      final extracted =
          await VideoConverter.unpackRecordlyIfNeeded(recordlyFile.path);
      expect(p.extension(extracted).toLowerCase(), '.mp4');
      expect(await File(extracted).readAsBytes(), payload);

      try {
        File(extracted).parent.deleteSync(recursive: true);
      } catch (_) {}
    });
  });

  group('ConversionQueueController', () {
    test('ref-counts cached input paths across multiple jobs', () async {
      final deleted = <String>[];
      final sharedPath = p.join(tempDir.path, 'shared_photo.jpg');
      final otherPath = p.join(tempDir.path, 'other_doc.txt');
      await File(sharedPath).writeAsString('img');
      await File(otherPath).writeAsString('txt');

      late ConversionQueueController controller;
      controller = ConversionQueueController(
        isAndroidOverride: true,
        autoSubscribePlatformEvents: false,
        deleteCachedFileOverride: (path) async {
          deleted.add(path);
          return true;
        },
        runJobOverride: (job, {onProcessPid, onExported}) async {
          // While job 1 finishes, job 2 (also using sharedPath) is still waiting
          if (job.sourcePath == sharedPath) {
            onExported?.call(AndroidExportResult(
              displayPath: 'Downloads/Vaivart/${job.id}.out',
              contentUri: 'content://downloads/${job.id}',
              fileName: '${job.id}.out',
            ));
          }
          return 'Downloads/Vaivart/${job.id}.out';
        },
      );

      controller.addFiles([sharedPath, sharedPath, otherPath]);
      expect(controller.jobs.length, 3);
      controller.updateTargetFormat(controller.jobs[0].id, 'PNG');
      controller.updateTargetFormat(controller.jobs[1].id, 'WEBP');

      await controller.startConversion();

      expect(controller.doneCount, 3);
      // Both shared jobs completed and other completed -> shared deleted once on last ref!
      expect(deleted.where((p) => p == sharedPath).length, 1);
      expect(deleted.where((p) => p == otherPath).length, 1);
      controller.dispose();
    });

    test('preserves cached input on failure until removed', () async {
      final deleted = <String>[];
      final failPath = p.join(tempDir.path, 'broken.png');
      await File(failPath).writeAsString('bad');

      final controller = ConversionQueueController(
        isAndroidOverride: true,
        autoSubscribePlatformEvents: false,
        deleteCachedFileOverride: (path) async {
          deleted.add(path);
          return true;
        },
        runJobOverride: (job, {onProcessPid, onExported}) async {
          throw Exception('Decode error');
        },
      );

      controller.addFiles([failPath]);
      await controller.startConversion();
      expect(controller.failedCount, 1);
      expect(deleted, isEmpty);

      controller.removeJob(controller.jobs.first.id);
      expect(deleted, [failPath]);
      controller.dispose();
    });
  });

  group('Responsive Android UI & Accessibility', () {
    testWidgets('uses NavigationBar on 390x844 phone and preserves queue across tabs',
        (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final sampleFile = File(p.join(tempDir.path, 'persistent_clip.mp4'));
      sampleFile.writeAsStringSync('vid');
      await tester.runAsync(() => EngineConfig.setOnboarded(true));

      final controller = ConversionQueueController(
        isAndroidOverride: true,
        autoSubscribePlatformEvents: false,
      );
      addTearDown(controller.dispose);
      controller.addFiles([sampleFile.path]);

      await tester.pumpWidget(FileConverterApp(
        isMobilePlatformOverride: true,
        queueController: controller,
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(AppSidebar), findsNothing);
      expect(find.text('persistent_clip.mp4'), findsOneWidget);

      // Switch to PDF tab, then Video, then back to Convert
      await tester.tap(find.text('PDF'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Merge PDFs'), findsAtLeastNWidgets(1));
      expect(find.text('persistent_clip.mp4'), findsNothing);

      await tester.tap(find.text('Video'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Merge Videos'), findsAtLeastNWidgets(1));
      expect(find.text('persistent_clip.mp4'), findsNothing);

      await tester.tap(find.text('Convert'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('persistent_clip.mp4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses NavigationRail on 800x900 Android tablet',
        (WidgetTester tester) async {
      await tester.runAsync(() => EngineConfig.setOnboarded(true));
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const FileConverterApp(isMobilePlatformOverride: true),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(AppSidebar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('OnboardingScreen on Android uses SafeArea without ffmpeg options',
        (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 48, bottom: 34),
            ),
            child: OnboardingScreen(
              isAndroidOverride: true,
              onDone: () {},
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(SafeArea), findsAtLeastNWidgets(1));
      expect(find.text('VAIVART FOR ANDROID'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);
      expect(find.textContaining('Lightweight'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PdfSplitScreen does not overflow at 320px width with 300px keyboard',
        (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: Size(320, 640),
                viewInsets: EdgeInsets.only(bottom: 300),
              ),
              child: PdfSplitScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Split PDF'), findsAtLeastNWidgets(1));
      expect(find.text('Page range'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Merge screens build cleanly without overflow on narrow viewport',
        (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: PdfMergeScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Merge PDFs'), findsAtLeastNWidgets(1));

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: VideoMergeScreen())));
      await tester.pumpAndSettle();
      expect(find.text('Merge Videos'), findsAtLeastNWidgets(1));
      expect(tester.takeException(), isNull);
    });
  });
}
