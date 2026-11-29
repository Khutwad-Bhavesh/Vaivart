import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_typography.dart';
import '../../../core/converters/ffmpeg_process_runner.dart';
import '../../../core/converters/video_converter.dart';
import '../../../core/engine/tool_resolver.dart';
import '../../../core/services/android_bridge.dart';
import '../../../core/services/history_service.dart';
import '../../../core/services/output_service.dart';

class VideoMergeScreen extends StatefulWidget {
  const VideoMergeScreen({super.key});

  @override
  State<VideoMergeScreen> createState() => _VideoMergeScreenState();
}

class _VideoMergeScreenState extends State<VideoMergeScreen> {
  static const _mergeJobId = 'video_merge';

  final List<String> _files = [];
  bool _merging = false;
  int? _activePid;
  double _progress = 0.0;
  String? _result;
  String? _outputUri;
  String? _error;
  bool _cancelled = false;
  StreamSubscription<AndroidProgressEvent>? _progressSub;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _progressSub = AndroidBridge.progressStream.listen((e) {
        if (e.jobId == _mergeJobId && _merging && mounted) {
          setState(() => _progress = e.progress.clamp(0.0, 1.0));
        }
      });
    }
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.video,
    );
    if (result == null || !mounted) return;
    setState(() {
      _files.addAll(
        result.files
            .map((f) => f.path)
            .whereType<String>()
            .where((path) => !_files.contains(path)),
      );
    });
  }

  void _removeFile(int i) {
    final path = _files[i];
    setState(() => _files.removeAt(i));
    if (Platform.isAndroid && !_files.contains(path)) {
      unawaited(AndroidBridge.deleteCachedFile(path));
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final item = _files.removeAt(oldIndex);
      _files.insert(newIndex, item);
    });
  }

  Future<void> _cancelMerge() async {
    _cancelled = true;
    if (Platform.isAndroid) {
      await AndroidBridge.cancelJob(_mergeJobId);
    } else if (_activePid != null) {
      try {
        Process.killPid(_activePid!);
      } catch (_) {}
    }
  }

  Future<void> _merge() async {
    if (_files.length < 2) return;

    if (Platform.isAndroid && AndroidBridge.safUri == null) {
      final hasPerm = await AndroidBridge.ensureLegacyWritePermission();
      if (!hasPerm) {
        if (mounted) {
          setState(() {
            _error =
                'Storage permission is required on Android 9 to save into Downloads/Vaivart.';
          });
        }
        return;
      }
    }

    setState(() {
      _merging = true;
      _activePid = null;
      _progress = 0.0;
      _result = null;
      _outputUri = null;
      _error = null;
      _cancelled = false;
    });

    if (Platform.isAndroid) {
      await AndroidBridge.requestNotificationPermissionIfNeeded();
      await AndroidBridge.startForegroundBatch(
        title: 'Merging Videos',
        subtitle: '${_files.length} clips',
        percent: 0,
      );
    }

    try {
      final outputDir = await OutputService.getOutputDir();
      final stagedPath = await VideoConverter.mergeVideos(
        sourcePaths: _files,
        outputDir: outputDir,
        jobId: _mergeJobId,
        onProcessPid: (pid) {
          if (!mounted) return;
          setState(() => _activePid = pid);
        },
      );

      String displayPath = stagedPath;
      String? contentUri;
      String fileName = p.basename(stagedPath);

      if (Platform.isAndroid) {
        final exported =
            await AndroidBridge.exportToOutput(stagingPath: stagedPath);
        if (exported != null) {
          displayPath = exported.displayPath;
          contentUri = exported.contentUri;
          if (exported.fileName.isNotEmpty) fileName = exported.fileName;
        }
      }

      await HistoryService.addEntry(HistoryEntry(
        fileName: fileName,
        fromFormat: '${_files.length} VID',
        toFormat: 'MP4',
        outputPath: displayPath,
        displayPath: displayPath,
        contentUri: contentUri,
        convertedAt: DateTime.now(),
        success: true,
      ));

      if (!mounted) return;
      setState(() {
        _result = displayPath;
        _outputUri = contentUri ?? displayPath;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _error = (_cancelled || msg.toLowerCase().contains('cancel'))
            ? 'Merge cancelled'
            : msg;
      });
    } finally {
      if (Platform.isAndroid) {
        await AndroidBridge.stopForegroundBatch();
      }
      if (mounted) setState(() => _merging = false);
    }
  }

  Future<void> _openResult() async {
    final target = _outputUri ?? _result;
    if (target == null) return;
    if (Platform.isAndroid) {
      await AndroidBridge.openOutput(target,
          fileNameHint: p.basename(_result ?? 'merged.mp4'));
    } else {
      await ToolResolver.openFolder(File(target).parent.path);
    }
  }

  Future<void> _shareResult() async {
    final target = _outputUri ?? _result;
    if (target == null || !Platform.isAndroid) return;
    await AndroidBridge.shareOutput(target,
        fileNameHint: p.basename(_result ?? 'merged.mp4'));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final bg = isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;
    final pad = MediaQuery.of(context).size.width < 600 ? 16.0 : 24.0;

    return Padding(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Merge Videos',
              style: AppTypography.label.copyWith(color: textSecondary)),
          const SizedBox(height: 4),
          Text(
            Platform.isAndroid
                ? 'Combine clips into one MP4. Mixed formats & resolutions are normalized automatically.'
                : 'Add videos to combine into one file. Ensure they share the same format.',
            style: AppTypography.caption.copyWith(color: textTertiary),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _merging ? null : _pickFiles,
            icon: const Icon(Icons.add, size: 16, color: AppColors.teal),
            label: Text('Add Videos',
                style: AppTypography.caption.copyWith(color: AppColors.teal)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              backgroundColor: bg,
              side: BorderSide(color: border, width: 0.5),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _files.isEmpty
                ? Center(
                    child: Text('No videos added yet',
                        style:
                            AppTypography.body.copyWith(color: textTertiary)),
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: _files.length,
                    onReorder: _onReorder,
                    proxyDecorator: (child, index, animation) => Material(
                      color: Colors.transparent,
                      child: child,
                    ),
                    itemBuilder: (context, i) {
                      final path = _files[i];
                      final name = p.basename(path);
                      return Container(
                        key: ValueKey(path),
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: bg,
                          border: Border.all(color: border, width: 0.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: i,
                              child: SizedBox(
                                width: 36,
                                height: 40,
                                child: Icon(Icons.drag_handle_rounded,
                                    size: 18, color: textTertiary),
                              ),
                            ),
                            Container(
                              width: 32,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.vidBg,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'VID',
                                style: TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.vidFg,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                name,
                                style: AppTypography.body
                                    .copyWith(color: textPrimary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              onPressed:
                                  _merging ? null : () => _removeFile(i),
                              constraints: const BoxConstraints(
                                  minWidth: 44, minHeight: 44),
                              padding: EdgeInsets.zero,
                              icon: Icon(Icons.close,
                                  size: 16, color: textTertiary),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (_merging) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _progress > 0 ? _progress : null,
                      minHeight: 4,
                      backgroundColor: border,
                      color: AppColors.teal,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _progress > 0 ? '${(_progress * 100).round()}%' : 'Merging...',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.teal,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AppTypography.caption.copyWith(
                color: _cancelled ? textSecondary : const Color(0xFFE24B4A),
              ),
            ),
          ],
          if (_result != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Saved to $_result',
                    style:
                        AppTypography.caption.copyWith(color: AppColors.teal),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: _openResult,
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text('Open'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    foregroundColor: AppColors.teal,
                  ),
                ),
                if (Platform.isAndroid)
                  IconButton(
                    onPressed: _shareResult,
                    tooltip: 'Share',
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: Icon(Icons.share_outlined,
                        size: 18, color: textSecondary),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _files.length < 2 || _merging ? null : _merge,
                  style: TextButton.styleFrom(
                    backgroundColor: _files.length < 2 || _merging
                        ? border
                        : AppColors.teal,
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(
                    _merging
                        ? (!Platform.isAndroid &&
                                FfmpegProcessRunner.isDebugMode &&
                                _activePid != null
                            ? 'Merging (PID $_activePid)...'
                            : 'Merging...')
                        : 'Merge Videos',
                    style: AppTypography.label.copyWith(
                      color: _files.length < 2
                          ? textTertiary
                          : AppColors.tealLight,
                    ),
                  ),
                ),
              ),
              if (_merging) ...[
                const SizedBox(width: 10),
                TextButton(
                  onPressed: _cancelMerge,
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xFFE24B4A),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(84, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Cancel'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
