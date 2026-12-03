import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../converters/converter_dispatcher.dart';
import '../converters/pdf_converter.dart';
import '../models/conversion_job.dart';
import 'android_bridge.dart';
import 'history_service.dart';
import 'output_service.dart';

typedef ConversionRunnerFn = Future<String> Function(
  ConversionJob job, {
  void Function(int pid)? onProcessPid,
  void Function(AndroidExportResult exported)? onExported,
});

typedef ImageToPdfFn = Future<String> Function({
  required List<String> imagePaths,
  required String outputDir,
  required String baseName,
});

/// Persistent queue and execution controller shared across navigation tabs.
///
/// Manages queued jobs, Android foreground service lifecycle, native progress
/// stream events, incoming share intents, ref-counted temporary cache input
/// deletion, and multi-image-to-PDF batch combining.
class ConversionQueueController extends ChangeNotifier {
  ConversionQueueController({
    bool? isAndroidOverride,
    Future<bool> Function(String path)? deleteCachedFileOverride,
    ConversionRunnerFn? runJobOverride,
    ImageToPdfFn? imageToPdfOverride,
    bool autoSubscribePlatformEvents = true,
  })  : _isAndroidOverride = isAndroidOverride,
        _deleteCachedFileOverride = deleteCachedFileOverride,
        _runJobOverride = runJobOverride,
        _imageToPdfOverride = imageToPdfOverride {
    if (autoSubscribePlatformEvents) {
      _subscribePlatformStreams();
    }
  }

  final bool? _isAndroidOverride;
  final Future<bool> Function(String path)? _deleteCachedFileOverride;
  final ConversionRunnerFn? _runJobOverride;
  final ImageToPdfFn? _imageToPdfOverride;

  final List<ConversionJob> _jobs = <ConversionJob>[];
  bool _isConverting = false;
  bool _cancelAllRequested = false;
  bool _disposed = false;
  int _lastNotifiedPercent = -1;
  int _batchCompleted = 0;
  int _batchTotal = 0;

  StreamSubscription<AndroidProgressEvent>? _progressSub;
  StreamSubscription<List<String>>? _sharedFilesSub;
  StreamSubscription<void>? _cancelSub;

  void Function(List<String> paths)? onIncomingSharedFiles;
  void Function(String message, {bool isError})? onStatusMessage;

  bool get _isAndroid => _isAndroidOverride ?? Platform.isAndroid;

  UnmodifiableListView<ConversionJob> get jobs => UnmodifiableListView(_jobs);
  bool get isConverting => _isConverting;
  int get waitingCount =>
      _jobs.where((j) => j.status == JobStatus.waiting).length;
  int get doneCount => _jobs.where((j) => j.status == JobStatus.done).length;
  int get failedCount =>
      _jobs.where((j) => j.status == JobStatus.failed).length;

  /// Waiting queued image jobs eligible to combine into a single multi-page PDF.
  List<ConversionJob> get combinableImages => _jobs
      .where((j) => j.status == JobStatus.waiting && j.isImage)
      .toList(growable: false);

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _subscribePlatformStreams() {
    if (!_isAndroid) return;
    _progressSub = AndroidBridge.progressStream.listen(_handleProgressEvent);
    _sharedFilesSub = AndroidBridge.sharedFilesStream.listen(_handleSharedFiles);
    _cancelSub = AndroidBridge.cancelRequestedStream.listen((_) {
      unawaited(cancelAll());
    });
  }

  void _handleProgressEvent(AndroidProgressEvent event) {
    final idx = _jobs.indexWhere((j) => j.id == event.jobId);
    if (idx == -1) return;
    final job = _jobs[idx];
    if (job.status != JobStatus.converting) return;

    final clamped = event.progress.clamp(0.0, 1.0);
    _jobs[idx] = job.copyWith(progress: clamped);
    _safeNotify();

    if (_batchTotal > 0) {
      final overall =
          (((_batchCompleted + clamped) / _batchTotal) * 100).round().clamp(0, 99);
      if ((overall - _lastNotifiedPercent).abs() >= 2) {
        _lastNotifiedPercent = overall;
        unawaited(AndroidBridge.startForegroundBatch(
          title: 'Converting ${job.fileName}',
          subtitle: '${_batchCompleted + 1} of $_batchTotal ($overall%)',
          percent: overall,
        ));
      }
    }
  }

  void _handleSharedFiles(List<String> paths) {
    if (paths.isEmpty) return;
    addFiles(paths);
    onIncomingSharedFiles?.call(paths);
  }

  Future<void> checkInitialSharedFiles() async {
    if (!_isAndroid) return;
    final paths = await AndroidBridge.consumeInitialSharedFiles();
    if (paths.isNotEmpty) {
      _handleSharedFiles(paths);
    }
  }

  void addFiles(List<String> paths) {
    if (paths.isEmpty) return;
    for (final path in paths) {
      if (path.trim().isEmpty) continue;
      _jobs.add(ConversionJob.fromFile(path, isAndroidOverride: _isAndroid));
    }
    _safeNotify();
  }

  void updateTargetFormat(String jobId, String targetFormat) {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final job = _jobs[idx];
    if (job.status == JobStatus.converting) return;
    _jobs[idx] = job.copyWith(
      targetFormat: targetFormat,
      status: job.status == JobStatus.done ? JobStatus.waiting : job.status,
      progress: job.status == JobStatus.done ? 0.0 : job.progress,
      clearError: true,
    );
    _safeNotify();
  }

  void updateResolution(String jobId, String resolution) {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final job = _jobs[idx];
    if (job.status == JobStatus.converting) return;
    _jobs[idx] = job.copyWith(resolution: resolution);
    _safeNotify();
  }

  void retryJob(String jobId) {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final job = _jobs[idx];
    if (job.status != JobStatus.failed && job.status != JobStatus.cancelled) {
      return;
    }
    _jobs[idx] = job.copyWith(
      status: JobStatus.waiting,
      progress: 0.0,
      clearError: true,
      clearProcessPid: true,
    );
    _safeNotify();
  }

  void removeJob(String jobId) {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    final removed = _jobs[idx];
    if (removed.status == JobStatus.converting) return;
    _jobs.removeAt(idx);
    _safeNotify();
    _maybeCleanupCachedInput(removed.sourcePath);
  }

  void clearDone() {
    final removedPaths = <String>[];
    _jobs.removeWhere((j) {
      final shouldRemove =
          j.status == JobStatus.done || j.status == JobStatus.cancelled;
      if (shouldRemove) removedPaths.add(j.sourcePath);
      return shouldRemove;
    });
    _safeNotify();
    for (final path in removedPaths.toSet()) {
      _maybeCleanupCachedInput(path);
    }
  }

  void clearAll() {
    final removedPaths = <String>[];
    _jobs.removeWhere((j) {
      final shouldRemove = j.status != JobStatus.converting;
      if (shouldRemove) removedPaths.add(j.sourcePath);
      return shouldRemove;
    });
    _safeNotify();
    for (final path in removedPaths.toSet()) {
      _maybeCleanupCachedInput(path);
    }
  }

  void _maybeCleanupCachedInput(String sourcePath) {
    final stillReferenced = _jobs.any(
      (j) =>
          j.sourcePath == sourcePath &&
          (j.status == JobStatus.waiting ||
              j.status == JobStatus.converting ||
              j.status == JobStatus.failed),
    );
    if (stillReferenced) return;

    final deleteFn = _deleteCachedFileOverride;
    if (deleteFn != null) {
      unawaited(deleteFn(sourcePath));
    } else if (_isAndroid) {
      unawaited(AndroidBridge.deleteCachedFile(sourcePath));
    }
  }

  bool _needsForegroundService(List<ConversionJob> waiting) {
    if (!_isAndroid || waiting.isEmpty) return false;
    if (waiting.length > 1) return true;
    final only = waiting.first;
    final ext = only.extension.toLowerCase();
    return only.isVideo ||
        ext == 'mp3' ||
        ext == 'wav' ||
        ext == 'ogg' ||
        ext == 'flac' ||
        ext == 'aac' ||
        ext == 'm4a' ||
        ext == 'opus' ||
        ext == 'amr' ||
        ext == 'pdf' ||
        ext == 'html' ||
        ext == 'htm';
  }

  Future<void> startConversion() async {
    if (_isConverting) return;
    final waitingSnapshot =
        _jobs.where((j) => j.status == JobStatus.waiting).toList();
    if (waitingSnapshot.isEmpty) return;

    _isConverting = true;
    _cancelAllRequested = false;
    _batchCompleted = 0;
    _batchTotal = waitingSnapshot.length;
    _lastNotifiedPercent = -1;
    _safeNotify();

    final useForeground = _needsForegroundService(waitingSnapshot);
    if (useForeground) {
      await AndroidBridge.requestNotificationPermissionIfNeeded();
      await AndroidBridge.startForegroundBatch(
        title: 'Vaivart Converting',
        subtitle: '0 of $_batchTotal files',
        percent: 0,
      );
    }

    int succeeded = 0;
    int failed = 0;
    try {
      for (final planned in waitingSnapshot) {
        final idx = _jobs.indexWhere((j) => j.id == planned.id);
        if (idx == -1) continue;
        final current = _jobs[idx];
        if (current.status != JobStatus.waiting) continue;

        if (_cancelAllRequested) {
          _jobs[idx] = current.copyWith(
            status: JobStatus.cancelled,
            progress: 0.0,
            clearProcessPid: true,
          );
          _safeNotify();
          _maybeCleanupCachedInput(current.sourcePath);
          continue;
        }

        if (current.targetFormat == null || current.targetFormat!.isEmpty) {
          _jobs[idx] = current.copyWith(
            status: JobStatus.failed,
            errorMessage:
                'No supported target format for .${current.extension.toLowerCase()}',
          );
          failed++;
          _batchCompleted++;
          _safeNotify();
          continue;
        }

        _jobs[idx] = current.copyWith(
          status: JobStatus.converting,
          progress: 0.0,
          clearError: true,
          clearProcessPid: true,
        );
        _safeNotify();

        if (useForeground) {
          final pct =
              ((_batchCompleted / _batchTotal) * 100).round().clamp(0, 99);
          _lastNotifiedPercent = pct;
          unawaited(AndroidBridge.startForegroundBatch(
            title: 'Converting ${current.fileName}',
            subtitle: '${_batchCompleted + 1} of $_batchTotal',
            percent: pct,
          ));
        }

        AndroidExportResult? exported;
        try {
          final runFn = _runJobOverride ?? ConverterDispatcher.run;
          final outResult = await runFn(
            current,
            onProcessPid: (pid) {
              final curIdx = _jobs.indexWhere((j) => j.id == current.id);
              if (curIdx != -1) {
                _jobs[curIdx] = _jobs[curIdx].copyWith(processPid: pid);
                _safeNotify();
              }
            },
            onExported: (res) {
              exported = res;
            },
          );

          final curIdx = _jobs.indexWhere((j) => j.id == current.id);
          if (curIdx != -1) {
            _jobs[curIdx] = _jobs[curIdx].copyWith(
              status: JobStatus.done,
              progress: 1.0,
              clearProcessPid: true,
              outputUri: exported?.contentUri ?? outResult,
              outputDisplayPath: exported?.displayPath ?? outResult,
            );
          }
          succeeded++;
          _batchCompleted++;
          _safeNotify();
          _maybeCleanupCachedInput(current.sourcePath);
        } catch (e) {
          final msg = e.toString().replaceFirst('Exception: ', '');
          final wasCancelled = _cancelAllRequested ||
              msg.toLowerCase().contains('cancel');
          final curIdx = _jobs.indexWhere((j) => j.id == current.id);
          if (curIdx != -1) {
            _jobs[curIdx] = _jobs[curIdx].copyWith(
              status: wasCancelled ? JobStatus.cancelled : JobStatus.failed,
              progress: 0.0,
              clearProcessPid: true,
              errorMessage: wasCancelled ? null : msg,
            );
          }
          if (!wasCancelled) failed++;
          _batchCompleted++;
          _safeNotify();
          if (wasCancelled) {
            _maybeCleanupCachedInput(current.sourcePath);
          }
        }
      }

      if (_cancelAllRequested) {
        onStatusMessage?.call('Conversion cancelled');
      } else if (failed > 0 && succeeded == 0) {
        onStatusMessage?.call(
          '$failed conversion${failed == 1 ? '' : 's'} failed — tap error badge for details',
          isError: true,
        );
      } else if (failed > 0) {
        onStatusMessage?.call(
          '$succeeded converted, $failed failed',
          isError: true,
        );
      } else if (succeeded > 0) {
        onStatusMessage?.call(
          '$succeeded file${succeeded == 1 ? '' : 's'} saved to ${OutputService.getDisplayOutputLocation()}',
        );
      }
    } finally {
      _isConverting = false;
      _cancelAllRequested = false;
      _batchCompleted = 0;
      _batchTotal = 0;
      _lastNotifiedPercent = -1;
      if (useForeground) {
        await AndroidBridge.stopForegroundBatch();
      }
      _safeNotify();
    }
  }

  Future<void> cancelAll() async {
    _cancelAllRequested = true;

    for (int i = 0; i < _jobs.length; i++) {
      final job = _jobs[i];
      if (job.status == JobStatus.waiting) {
        _jobs[i] = job.copyWith(
          status: JobStatus.cancelled,
          progress: 0.0,
          clearProcessPid: true,
        );
        _maybeCleanupCachedInput(job.sourcePath);
      } else if (job.status == JobStatus.converting) {
        if (_isAndroid) {
          unawaited(AndroidBridge.cancelJob(job.id));
        } else if (job.processPid != null) {
          try {
            Process.killPid(job.processPid!);
          } catch (_) {}
        }
      }
    }
    _safeNotify();
  }

  /// Combines all queued waiting image jobs into a single multi-page PDF.
  Future<void> combineImagesToPdf() async {
    if (_isConverting) return;
    final imageJobs = combinableImages;
    if (imageJobs.length < 2) return;

    if (_isAndroid && AndroidBridge.safUri == null) {
      final hasPerm = await AndroidBridge.ensureLegacyWritePermission();
      if (!hasPerm) {
        onStatusMessage?.call(
          'Storage permission is required on Android 9 to save into Downloads/Vaivart.',
          isError: true,
        );
        return;
      }
    }

    _isConverting = true;
    _cancelAllRequested = false;
    _safeNotify();

    if (_isAndroid) {
      await AndroidBridge.requestNotificationPermissionIfNeeded();
      await AndroidBridge.startForegroundBatch(
        title: 'Creating Combined PDF',
        subtitle: '${imageJobs.length} images',
        percent: -1,
      );
    }

    try {
      for (final j in imageJobs) {
        final idx = _jobs.indexWhere((x) => x.id == j.id);
        if (idx != -1) {
          _jobs[idx] = _jobs[idx].copyWith(
            status: JobStatus.converting,
            clearError: true,
          );
        }
      }
      _safeNotify();

      final outputDir = await OutputService.getOutputDir();
      final baseName = 'images_combined_${DateTime.now().millisecondsSinceEpoch}';
      final toPdfFn = _imageToPdfOverride ?? PdfConverter.imageToPdf;
      final stagedPath = await toPdfFn(
        imagePaths: imageJobs.map((j) => j.sourcePath).toList(growable: false),
        outputDir: outputDir,
        baseName: baseName,
      );

      String finalUri = stagedPath;
      String displayPath = stagedPath;
      String historyName = p.basename(stagedPath);

      if (_isAndroid) {
        final exported =
            await AndroidBridge.exportToOutput(stagingPath: stagedPath);
        if (exported != null) {
          finalUri = exported.contentUri;
          displayPath = exported.displayPath;
          if (exported.fileName.isNotEmpty) historyName = exported.fileName;
        }
      }

      await HistoryService.addEntry(HistoryEntry(
        fileName: historyName,
        fromFormat: '${imageJobs.length} IMG',
        toFormat: 'PDF',
        outputPath: displayPath,
        displayPath: displayPath,
        contentUri: _isAndroid ? finalUri : null,
        convertedAt: DateTime.now(),
        success: true,
      ));

      for (final j in imageJobs) {
        final idx = _jobs.indexWhere((x) => x.id == j.id);
        if (idx != -1) {
          _jobs[idx] = _jobs[idx].copyWith(
            targetFormat: 'PDF',
            status: JobStatus.done,
            progress: 1.0,
            outputUri: finalUri,
            outputDisplayPath: displayPath,
          );
        }
        _maybeCleanupCachedInput(j.sourcePath);
      }

      onStatusMessage?.call('Combined PDF saved to $displayPath');
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      for (final j in imageJobs) {
        final idx = _jobs.indexWhere((x) => x.id == j.id);
        if (idx != -1) {
          _jobs[idx] = _jobs[idx].copyWith(
            status: JobStatus.failed,
            progress: 0.0,
            errorMessage: msg,
          );
        }
      }
      onStatusMessage?.call('PDF combine failed: $msg', isError: true);
    } finally {
      _isConverting = false;
      if (_isAndroid) {
        await AndroidBridge.stopForegroundBatch();
      }
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _progressSub?.cancel();
    _sharedFilesSub?.cancel();
    _cancelSub?.cancel();
    super.dispose();
  }
}
