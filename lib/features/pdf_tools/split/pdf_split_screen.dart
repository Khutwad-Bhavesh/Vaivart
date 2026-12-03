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

enum SplitMode { range, everyN, oddEven }

class PdfSplitScreen extends StatefulWidget {
  const PdfSplitScreen({super.key});

  @override
  State<PdfSplitScreen> createState() => _PdfSplitScreenState();
}

class _PdfSplitScreenState extends State<PdfSplitScreen> {
  String? _filePath;
  int? _pageCount;
  SplitMode _mode = SplitMode.range;
  final _rangeController = TextEditingController(text: '1-3,5,7-9');
  final _nController = TextEditingController(text: '2');
  bool _splitting = false;
  String? _result;
  String? _primaryOpenTarget;
  String? _error;

  @override
  void dispose() {
    _rangeController.dispose();
    _nController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (result == null || !mounted) return;
    final path = result.files.first.path;
    if (path == null) return;
    setState(() {
      _filePath = path;
      _pageCount = null;
      _result = null;
      _error = null;
    });
    try {
      final count = await PdfToolsConverter.getPageCount(path);
      if (mounted) setState(() => _pageCount = count);
    } catch (_) {}
  }

  Future<void> _split() async {
    if (_filePath == null) return;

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
      _splitting = true;
      _result = null;
      _primaryOpenTarget = null;
      _error = null;
    });

    if (Platform.isAndroid) {
      await AndroidBridge.requestNotificationPermissionIfNeeded();
      await AndroidBridge.startForegroundBatch(
        title: 'Splitting PDF',
        subtitle: p.basename(_filePath!),
        percent: -1,
      );
    }

    try {
      final outputDir = await OutputService.getOutputDir();
      final List<String> stagedOutputs;
      switch (_mode) {
        case SplitMode.range:
          stagedOutputs = await PdfToolsConverter.splitByRange(
            sourcePath: _filePath!,
            outputDir: outputDir,
            rangeStr: _rangeController.text,
          );
        case SplitMode.everyN:
          stagedOutputs = await PdfToolsConverter.splitEveryN(
            sourcePath: _filePath!,
            outputDir: outputDir,
            n: int.tryParse(_nController.text) ?? 1,
          );
        case SplitMode.oddEven:
          stagedOutputs = await PdfToolsConverter.splitOddEven(
            sourcePath: _filePath!,
            outputDir: outputDir,
          );
      }

      if (stagedOutputs.isEmpty) {
        throw Exception('No pages matched the split selection.');
      }

      int exportedCount = 0;
      String? firstTarget;
      String? lastDisplayDir;

      if (Platform.isAndroid) {
        for (final stagedPath in stagedOutputs) {
          final exported =
              await AndroidBridge.exportToOutput(stagingPath: stagedPath);
          if (exported != null) {
            exportedCount++;
            firstTarget ??= exported.contentUri;
            lastDisplayDir = exported.displayPath;
            await HistoryService.addEntry(HistoryEntry(
              fileName: exported.fileName.isNotEmpty
                  ? exported.fileName
                  : p.basename(stagedPath),
              fromFormat: 'PDF',
              toFormat: 'PDF',
              outputPath: exported.displayPath,
              displayPath: exported.displayPath,
              contentUri: exported.contentUri,
              convertedAt: DateTime.now(),
              success: true,
            ));
          }
        }
      } else {
        exportedCount = stagedOutputs.length;
        firstTarget = stagedOutputs.first;
        lastDisplayDir = outputDir;
        for (final out in stagedOutputs) {
          await HistoryService.addEntry(HistoryEntry(
            fileName: p.basename(out),
            fromFormat: 'PDF',
            toFormat: 'PDF',
            outputPath: out,
            convertedAt: DateTime.now(),
            success: true,
          ));
        }
      }

      if (!mounted) return;
      setState(() {
        _primaryOpenTarget = firstTarget;
        _result =
            'Saved $exportedCount file${exportedCount == 1 ? '' : 's'}'
            '${lastDisplayDir != null ? ' (${OutputService.getDisplayOutputLocation()})' : ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (Platform.isAndroid) {
        await AndroidBridge.stopForegroundBatch();
      }
      if (mounted) setState(() => _splitting = false);
    }
  }

  Future<void> _openFirst() async {
    final target = _primaryOpenTarget;
    if (target == null) return;
    if (Platform.isAndroid) {
      await AndroidBridge.openOutput(target, fileNameHint: 'split.pdf');
    } else {
      await ToolResolver.openFolder(File(target).parent.path);
    }
  }

  Future<void> _shareFirst() async {
    final target = _primaryOpenTarget;
    if (target == null || !Platform.isAndroid) return;
    await AndroidBridge.shareOutput(target, fileNameHint: 'split.pdf');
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Split PDF',
                      style:
                          AppTypography.label.copyWith(color: textSecondary)),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: _splitting ? null : _pickFile,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: _filePath != null ? AppColors.teal : border,
                          width: 0.5,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        color: bg,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.picture_as_pdf_outlined,
                              size: 16, color: textTertiary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _filePath != null
                                  ? (_pageCount != null && _pageCount! > 0
                                      ? '${p.basename(_filePath!)} • $_pageCount pages'
                                      : p.basename(_filePath!))
                                  : 'Select a PDF',
                              style: AppTypography.caption.copyWith(
                                color: _filePath != null
                                    ? textPrimary
                                    : textTertiary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text('Split by',
                      style:
                          AppTypography.caption.copyWith(color: textTertiary)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ModeChip(
                        label: 'Page range',
                        active: _mode == SplitMode.range,
                        onTap: () => setState(() => _mode = SplitMode.range),
                      ),
                      _ModeChip(
                        label: 'Every N pages',
                        active: _mode == SplitMode.everyN,
                        onTap: () => setState(() => _mode = SplitMode.everyN),
                      ),
                      _ModeChip(
                        label: 'Odd / Even',
                        active: _mode == SplitMode.oddEven,
                        onTap: () => setState(() => _mode = SplitMode.oddEven),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_mode == SplitMode.range) ...[
                    Text('Ranges (e.g. 1-3,5,7-9)',
                        style: AppTypography.caption
                            .copyWith(color: textTertiary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _rangeController,
                      style: AppTypography.body.copyWith(color: textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: border, width: 0.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(
                              color: AppColors.teal, width: 1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                  if (_mode == SplitMode.everyN) ...[
                    Text('Split every N pages',
                        style: AppTypography.caption
                            .copyWith(color: textTertiary)),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: 96,
                      child: TextField(
                        controller: _nController,
                        keyboardType: TextInputType.number,
                        style: AppTypography.body.copyWith(color: textPrimary),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                          enabledBorder: OutlineInputBorder(
                            borderSide: BorderSide(color: border, width: 0.5),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderSide: const BorderSide(
                                color: AppColors.teal, width: 1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_mode == SplitMode.oddEven)
                    Text('Splits into odd pages PDF and even pages PDF',
                        style: AppTypography.caption
                            .copyWith(color: textTertiary)),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            Text(
              'Error: $_error',
              style:
                  AppTypography.caption.copyWith(color: const Color(0xFFE24B4A)),
            ),
            const SizedBox(height: 8),
          ],
          if (_result != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    _result!,
                    style:
                        AppTypography.caption.copyWith(color: AppColors.teal),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_primaryOpenTarget != null)
                  TextButton.icon(
                    onPressed: _openFirst,
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('Open'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      foregroundColor: AppColors.teal,
                    ),
                  ),
                if (Platform.isAndroid && _primaryOpenTarget != null)
                  IconButton(
                    onPressed: _shareFirst,
                    tooltip: 'Share',
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: Icon(Icons.share_outlined,
                        size: 18, color: textSecondary),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: _filePath == null || _splitting ? null : _split,
              style: TextButton.styleFrom(
                backgroundColor:
                    _filePath == null || _splitting ? border : AppColors.teal,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(
                _splitting ? 'Splitting...' : 'Split PDF',
                style: AppTypography.label.copyWith(
                  color: _filePath == null ? textTertiary : AppColors.tealLight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ModeChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.teal : Colors.transparent,
            border: Border.all(
              color: active
                  ? AppColors.teal
                  : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
              width: 0.5,
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: AppTypography.caption.copyWith(
              color: active
                  ? AppColors.tealLight
                  : (isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary),
            ),
          ),
        ),
      ),
    );
  }
}
