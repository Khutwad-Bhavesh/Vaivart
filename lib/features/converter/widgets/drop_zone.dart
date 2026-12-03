import 'dart:io';
import 'package:flutter/material.dart';
import 'package:desktop_drop/desktop_drop.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_typography.dart';

class DropZone extends StatefulWidget {
  final Function(List<String>) onFilesDropped;
  final VoidCallback onBrowse;
  final VoidCallback? onPickMedia;

  const DropZone({
    super.key,
    required this.onFilesDropped,
    required this.onBrowse,
    this.onPickMedia,
  });

  @override
  State<DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<DropZone> {
  bool _hovering = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTouchMobile = Platform.isAndroid || Platform.isIOS;

    final border = _dragging || _hovering
        ? AppColors.teal
        : (isDark ? AppColors.darkBorder : AppColors.lightBorder);

    final bg = _dragging
        ? AppColors.teal.withValues(alpha: 0.1)
        : (isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary);

    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;

    final isNarrow = MediaQuery.of(context).size.width < 600 || isTouchMobile;

    final card = InkWell(
      onTap: widget.onBrowse,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          vertical: isTouchMobile ? 22 : 34,
          horizontal: 16,
        ),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border, width: 2),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                border: Border.all(color: border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.upload_outlined,
                size: 18,
                color: _dragging ? AppColors.teal : textTertiary,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _dragging
                  ? 'Drop files to add'
                  : (isNarrow ? 'Tap to select files' : 'Drop files here'),
              style: AppTypography.body.copyWith(
                color: _dragging ? AppColors.teal : textSecondary,
                fontWeight: _dragging ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            if (!isNarrow) ...[
              const SizedBox(height: 4),
              Text('or',
                  style: AppTypography.caption.copyWith(color: textTertiary)),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: widget.onBrowse,
                  icon: const Icon(Icons.folder_open_outlined, size: 15),
                  label: const Text('Browse files'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    foregroundColor: textSecondary,
                    backgroundColor:
                        isDark ? AppColors.darkBg : AppColors.lightBg,
                    side: BorderSide(color: border, width: 0.5),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                    textStyle: AppTypography.caption,
                  ),
                ),
                if (widget.onPickMedia != null)
                  OutlinedButton.icon(
                    onPressed: widget.onPickMedia,
                    icon: const Icon(Icons.photo_library_outlined, size: 15),
                    label: const Text('Photos & Videos'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      foregroundColor: AppColors.teal,
                      backgroundColor:
                          isDark ? AppColors.darkBg : AppColors.lightBg,
                      side: BorderSide(
                          color: AppColors.teal.withValues(alpha: 0.5),
                          width: 0.5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                      textStyle: AppTypography.caption,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );

    if (isTouchMobile) {
      return card;
    }

    return DropTarget(
      onDragDone: (detail) {
        setState(() => _dragging = false);
        final paths = detail.files.map((f) => f.path).toList();
        if (paths.isNotEmpty) {
          widget.onFilesDropped(paths);
        }
      },
      onDragEntered: (detail) => setState(() => _dragging = true),
      onDragExited: (detail) => setState(() => _dragging = false),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: card,
      ),
    );
  }
}
