import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/engine/tool_resolver.dart';
import '../../core/models/conversion_job.dart';
import '../../core/services/android_bridge.dart';
import '../../core/services/conversion_queue_controller.dart';
import '../../core/services/output_service.dart';
import 'widgets/drop_zone.dart';
import 'widgets/queue_item_tile.dart';

class ConverterScreen extends StatefulWidget {
  final ConversionQueueController? controller;

  const ConverterScreen({super.key, this.controller});

  @override
  State<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends State<ConverterScreen> {
  late ConversionQueueController _controller;
  late bool _ownsController;
  late String _outputDisplay;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? ConversionQueueController();
    _controller.addListener(_onQueueChanged);
    _outputDisplay = OutputService.getDisplayOutputLocation();
  }

  @override
  void didUpdateWidget(covariant ConverterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != null && widget.controller != _controller) {
      _controller.removeListener(_onQueueChanged);
      if (_ownsController) {
        _controller.dispose();
      }
      _controller = widget.controller!;
      _ownsController = false;
      _controller.addListener(_onQueueChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onQueueChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _onQueueChanged() {
    if (mounted) {
      setState(() {
        _outputDisplay = OutputService.getDisplayOutputLocation();
      });
    }
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.any,
    );
    if (result == null || !mounted) return;
    _controller.addFiles(
      result.files.map((f) => f.path).whereType<String>().toList(),
    );
  }

  Future<void> _pickMedia() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.media,
    );
    if (result == null || !mounted) return;
    _controller.addFiles(
      result.files.map((f) => f.path).whereType<String>().toList(),
    );
  }

  Future<void> _pickOutputDir() async {
    if (Platform.isAndroid) {
      await AndroidBridge.pickSafOutputFolder();
      if (!mounted) return;
      setState(() => _outputDisplay = OutputService.getDisplayOutputLocation());
      return;
    }

    final result = await FilePicker.getDirectoryPath();
    if (result == null) return;
    await OutputService.setOutputDir(result);
    if (!mounted) return;
    setState(() => _outputDisplay = result);
  }

  Future<void> _openJobOutput(ConversionJob job) async {
    final target = job.outputUri ?? job.outputDisplayPath;
    if (target == null || target.isEmpty) return;
    if (Platform.isAndroid) {
      final ok = await AndroidBridge.openOutput(
        target,
        fileNameHint: job.fileName,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('No app available on this device to open this file.')),
        );
      }
    } else {
      await ToolResolver.openFolder(File(target).parent.path);
    }
  }

  Future<void> _shareJobOutput(ConversionJob job) async {
    final target = job.outputUri ?? job.outputDisplayPath;
    if (target == null || target.isEmpty || !Platform.isAndroid) return;
    await AndroidBridge.shareOutput(target, fileNameHint: job.fileName);
  }

  void _showErrorDialog(ConversionJob job) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor:
            isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary,
        title: Text(
          'Conversion Failed',
          style: TextStyle(
              color: textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: SelectableText(
          '${job.fileName}\n\n${job.errorMessage ?? 'Unknown error'}',
          style: AppTypography.body.copyWith(color: textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _controller.retryJob(job.id);
            },
            child: const Text('Retry', style: TextStyle(color: AppColors.teal)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;

    final jobs = _controller.jobs;
    final isConverting = _controller.isConverting;
    final doneCount = _controller.doneCount;
    final waitingCount = _controller.waitingCount;
    final combinableCount = _controller.combinableImages.length;

    return Padding(
      padding: EdgeInsets.all(MediaQuery.of(context).size.width < 600 ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropZone(
            onFilesDropped: _controller.addFiles,
            onBrowse: _pickFiles,
            onPickMedia: Platform.isAndroid || Platform.isIOS ? _pickMedia : null,
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickOutputDir,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.folder_outlined, size: 16, color: textTertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _outputDisplay.isEmpty ? 'Loading...' : _outputDisplay,
                      style:
                          AppTypography.caption.copyWith(color: textSecondary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    'change',
                    style:
                        AppTypography.caption.copyWith(color: AppColors.teal),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (jobs.isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                Text(
                  isConverting
                      ? '$doneCount / ${jobs.length} converted'
                      : 'Queue — ${jobs.length} file${jobs.length == 1 ? '' : 's'}',
                  style: AppTypography.label.copyWith(color: textSecondary),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (!isConverting && combinableCount >= 2)
                      OutlinedButton.icon(
                        onPressed: _controller.combineImagesToPdf,
                        icon:
                            const Icon(Icons.picture_as_pdf_outlined, size: 14),
                        label: Text('Combine $combinableCount → PDF'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          foregroundColor: AppColors.teal,
                          side: BorderSide(
                              color: AppColors.teal.withValues(alpha: 0.5)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          textStyle: AppTypography.caption,
                        ),
                      ),
                    if (!isConverting && doneCount > 0)
                      TextButton(
                        onPressed: _controller.clearDone,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: Text(
                          'Clear done',
                          style: AppTypography.caption
                              .copyWith(color: textTertiary),
                        ),
                      ),
                    if (isConverting)
                      TextButton(
                        onPressed: _controller.cancelAll,
                        style: TextButton.styleFrom(
                          backgroundColor: const Color(0xFFE24B4A),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6)),
                        ),
                        child: Text(
                          'Cancel',
                          style:
                              AppTypography.label.copyWith(color: Colors.white),
                        ),
                      )
                    else
                      TextButton(
                        onPressed:
                            waitingCount > 0 ? _controller.startConversion : null,
                        style: TextButton.styleFrom(
                          backgroundColor:
                              waitingCount > 0 ? AppColors.teal : border,
                          foregroundColor: AppColors.tealLight,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 6),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6)),
                        ),
                        child: Text(
                          'Convert all',
                          style: AppTypography.label.copyWith(
                            color: waitingCount > 0
                                ? AppColors.tealLight
                                : textTertiary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: jobs.isEmpty ? 0 : doneCount / jobs.length,
                backgroundColor: border,
                color: AppColors.teal,
                minHeight: 3,
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.separated(
                itemCount: jobs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, i) {
                  final job = jobs[i];
                  return QueueItemTile(
                    key: ValueKey(job.id),
                    job: job,
                    onRemove: () => _controller.removeJob(job.id),
                    onFormatChanged: (f) =>
                        _controller.updateTargetFormat(job.id, f),
                    onResolutionChanged: (r) =>
                        _controller.updateResolution(job.id, r),
                    onRetry: () => _controller.retryJob(job.id),
                    onInspectError: () => _showErrorDialog(job),
                    onOpenOutput: job.status == JobStatus.done
                        ? () => _openJobOutput(job)
                        : null,
                    onShareOutput:
                        Platform.isAndroid && job.status == JobStatus.done
                            ? () => _shareJobOutput(job)
                            : null,
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Divider(color: border, thickness: 0.5),
            ),
            Text(
              Platform.isAndroid || Platform.isIOS
                  ? '100% offline — nothing leaves your device'
                  : '100% local — nothing leaves your machine',
              style: AppTypography.caption.copyWith(color: textTertiary),
            ),
          ] else
            Expanded(
              child: Center(
                child: Text(
                  'Add files to get started',
                  style: AppTypography.body.copyWith(color: textTertiary),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
