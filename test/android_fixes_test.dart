import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaivart/app.dart';
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/models/conversion_job.dart';
import 'package:vaivart/core/services/android_bridge.dart';
import 'package:vaivart/core/services/output_service.dart';
import 'package:vaivart/features/converter/widgets/queue_item_tile.dart';
import 'package:vaivart/features/pdf_tools/split/pdf_split_screen.dart';
import 'package:vaivart/features/video_tools/merge/video_merge_screen.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('vaivart_android_test_');
    EngineConfig.configDirOverride = tempDir.path;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
  });

  tearDown(() {
    EngineConfig.configDirOverride = null;
    EngineConfig.resetCacheForTesting();
    OutputService.resetCacheForTesting();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Mobile shell uses SafeArea and exposes Video Merge tab',
      (WidgetTester tester) async {
    await tester.runAsync(() => EngineConfig.setOnboarded(true));
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const FileConverterApp());
    await tester.pump();

    expect(find.byType(SafeArea), findsWidgets);
    expect(find.text('Convert'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    await tester.tap(find.text('Video'));
    await tester.pump();
    expect(find.byType(VideoMergeScreen), findsOneWidget);
  });

  testWidgets('QueueItemTile and PdfSplitScreen fit narrow 320px screens',
      (WidgetTester tester) async {
    final job = ConversionJob.fromFile('/tmp/very_long_screen_recording_name.mp4')
        .copyWith(processPid: 4242);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: Column(
              children: [
                QueueItemTile(
                  job: job,
                  onRemove: () {},
                  onFormatChanged: (_) {},
                  onResolutionChanged: (_) {},
                ),
                const Expanded(child: PdfSplitScreen()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('very_long_screen_recording_name.mp4'), findsOneWidget);
    expect(find.text('PID 4242'), findsOneWidget);
    expect(find.text('Page range'), findsOneWidget);
    expect(find.text('Every N pages'), findsOneWidget);
    expect(find.text('Odd / Even'), findsOneWidget);
  });

  test('AndroidBridge desktop guards return safe defaults', () async {
    expect(await AndroidBridge.initPaths(), isNull);
    expect(await AndroidBridge.exportToDownloads('/tmp/missing.png'), isNull);
    expect(await AndroidBridge.openPath('/tmp'), isFalse);
  });
}
