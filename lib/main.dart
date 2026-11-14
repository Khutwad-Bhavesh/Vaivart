// || श्री ||

/// The entry point for the Vaivart application.
///
/// This file initializes the application, configures low-memory engine caches,
/// and delegates execution to the graphical UI [FileConverterApp].
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'app.dart';
import 'core/converters/ffmpeg_process_runner.dart';
import 'core/services/android_bridge.dart';
import 'core/services/memory_optimizer.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    await AndroidBridge.initPaths();
  }
  FfmpegProcessRunner.debugLogger = debugPrint;

  // Vaivart renders vector icons and shapes rather than large photo grids;
  // cap Flutter's default 100 MiB ImageCache to 4 MiB to keep idle RAM lean.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 20;
  imageCache.maximumSizeBytes = 4 << 20;

  MemoryOptimizer.onTrimCaches = () {
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
  };

  runApp(const FileConverterApp());
}
