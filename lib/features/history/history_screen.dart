import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/engine/tool_resolver.dart';
import '../../core/services/android_bridge.dart';
import '../../core/services/history_service.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<HistoryEntry> _entries = [];
  List<HistoryEntry> _filtered = [];
  final _searchController = TextEditingController();
  bool _loading = true;
  StreamSubscription<void>? _historySub;

  @override
  void initState() {
    super.initState();
    _load();
    _searchController.addListener(_filter);
    _historySub = HistoryService.onChanged.listen((_) => _load());
  }

  @override
  void dispose() {
    _historySub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await HistoryService.getHistory();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
    _applyFilter();
  }

  void _filter() {
    if (mounted) {
      setState(_applyFilter);
    }
  }

  void _applyFilter() {
    final q = _searchController.text.toLowerCase();
    _filtered = q.isEmpty
        ? _entries
        : _entries
            .where((e) =>
                e.fileName.toLowerCase().contains(q) ||
                e.fromFormat.toLowerCase().contains(q) ||
                e.toFormat.toLowerCase().contains(q) ||
                e.readableLocation.toLowerCase().contains(q))
            .toList();
  }

  Future<void> _clearAll() async {
    await HistoryService.clearHistory();
    if (!mounted) return;
    setState(() {
      _entries = [];
      _filtered = [];
    });
  }

  Future<void> _openEntry(HistoryEntry entry) async {
    if (Platform.isAndroid) {
      final exists = await AndroidBridge.outputExists(entry.openTarget);
      if (!exists) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('File was moved or deleted.')),
          );
        }
        return;
      }
      final ok = await AndroidBridge.openOutput(
        entry.openTarget,
        fileNameHint: entry.fileName,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('No app available to open this file type.')),
        );
      }
      return;
    }

    final dir = File(entry.outputPath).parent.path;
    await ToolResolver.openFolder(dir);
  }

  Future<void> _shareEntry(HistoryEntry entry) async {
    if (!Platform.isAndroid) return;
    final exists = await AndroidBridge.outputExists(entry.openTarget);
    if (!exists) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File was moved or deleted.')),
        );
      }
      return;
    }
    await AndroidBridge.shareOutput(
      entry.openTarget,
      fileNameHint: entry.fileName,
    );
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
          Row(
            children: [
              Text('History',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: textPrimary)),
              const Spacer(),
              if (_entries.isNotEmpty)
                TextButton(
                  onPressed: _clearAll,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: const Color(0xFFE24B4A),
                  ),
                  child: Text('Clear all',
                      style: AppTypography.caption
                          .copyWith(color: const Color(0xFFE24B4A))),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            style: AppTypography.body.copyWith(color: textPrimary),
            decoration: InputDecoration(
              hintText: 'Search conversions...',
              hintStyle: AppTypography.body.copyWith(color: textTertiary),
              prefixIcon: Icon(Icons.search, size: 16, color: textTertiary),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: const BorderSide(color: AppColors.teal, width: 1),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.teal))
                : _filtered.isEmpty
                    ? Center(
                        child: Text('No conversions yet',
                            style: AppTypography.body
                                .copyWith(color: textTertiary)))
                    : ListView.separated(
                        itemCount: _filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, i) {
                          final e = _filtered[i];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: bg,
                              border: Border.all(color: border, width: 0.5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color:
                                        AppColors.teal.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '${e.fromFormat} → ${e.toFormat}',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.teal,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.fileName,
                                        style: AppTypography.body
                                            .copyWith(color: textPrimary),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        '${_formatDate(e.convertedAt)} • ${e.readableLocation}',
                                        style: AppTypography.caption
                                            .copyWith(color: textTertiary),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _openEntry(e),
                                  tooltip: Platform.isAndroid
                                      ? 'Open file'
                                      : 'Open folder',
                                  constraints: const BoxConstraints(
                                      minWidth: 44, minHeight: 44),
                                  icon: Icon(
                                    Platform.isAndroid
                                        ? Icons.open_in_new_rounded
                                        : Icons.folder_outlined,
                                    size: 18,
                                    color: AppColors.teal,
                                  ),
                                ),
                                if (Platform.isAndroid)
                                  IconButton(
                                    onPressed: () => _shareEntry(e),
                                    tooltip: 'Share',
                                    constraints: const BoxConstraints(
                                        minWidth: 44, minHeight: 44),
                                    icon: Icon(
                                      Icons.share_outlined,
                                      size: 18,
                                      color: textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }
}
