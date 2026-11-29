import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_typography.dart';
import '../../../core/converters/pdf_tools_converter.dart';
import '../../../core/engine/tool_resolver.dart';
import '../../../core/services/android_bridge.dart';
import '../../../core/services/history_service.dart';
import '../../../core/services/output_service.dart';

class PdfMergeScreen extends StatefulWidget {
  const PdfMergeScreen({super.key});

  @override
  State<PdfMergeScreen> createState() => _PdfMergeScreenState();
}

class _PdfMergeScreenState extends State<PdfMergeScreen> {
  final List<String> _files = [];
  bool _merging = false;
  String? _result;
  String? _outputUri;
  String? _error;

  Future<void> _pickFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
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
      _result = null;
      _outputUri = null;
      _error = null;
    });

    if (Platform.isAndroid) {
      await AndroidBridge.requestNotificationPermissionIfNeeded();
      await AndroidBridge.startForegroundBatch(
        title: 'Merging PDFs',
        subtitle: '${_files.length} files',
        percent: -1,
      );
    }

    try {
      final outputDir = await OutputService.getOutputDir();
      final stagedPath = await PdfToolsConverter.merge(
        sourcePaths: _files,
        outputDir: outputDir,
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
        fromFormat: '${_files.length} PDF',
        toFormat: 'PDF',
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
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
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
      final ok = await AndroidBridge.openOutput(target,
          fileNameHint: p.basename(_result ?? 'merged.pdf'));
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No PDF viewer found on device.')),
        );
      }
    } else {
      await ToolResolver.openFolder(File(target).parent.path);
    }
  }

  Future<void> _shareResult() async {
    final target = _outputUri ?? _result;
    if (target == null || !Platform.isAndroid) return;
    await AndroidBridge.shareOutput(target,
        fileNameHint: p.basename(_result ?? 'merged.pdf'));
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
          Text('Merge PDFs',
              style: AppTypography.label.copyWith(color: textSecondary)),
          const SizedBox(height: 4),
          Text('Add PDFs in order. Drag the handle to reorder.',
              style: AppTypography.caption.copyWith(color: textTertiary)),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _merging ? null : _pickFiles,
            icon: const Icon(Icons.add, size: 16, color: AppColors.teal),
            label: Text('Add PDFs',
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
                    child: Text('No PDFs added yet',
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
                              width: 28,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.pdfBg,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'PDF',
                                style: TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.pdfFg,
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
                              onPressed: _merging ? null : () => _removeFile(i),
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
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              'Error: $_error',
              style:
                  AppTypography.caption.copyWith(color: const Color(0xFFE24B4A)),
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
          SizedBox(
            width: double.infinity,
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
                _merging ? 'Merging...' : 'Merge PDFs',
                style: AppTypography.label.copyWith(
                  color: _files.length < 2 ? textTertiary : AppColors.tealLight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
