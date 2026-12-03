import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_typography.dart';
import '../../../core/converters/ffmpeg_process_runner.dart';
import '../../../core/models/conversion_job.dart';

class QueueItemTile extends StatelessWidget {
  final ConversionJob job;
  final VoidCallback onRemove;
  final ValueChanged<String> onFormatChanged;
  final ValueChanged<String>? onResolutionChanged;
  final VoidCallback? onOpenOutput;
  final VoidCallback? onShareOutput;
  final VoidCallback? onInspectError;
  final VoidCallback? onRetry;

  const QueueItemTile({
    super.key,
    required this.job,
    required this.onRemove,
    required this.onFormatChanged,
    this.onResolutionChanged,
    this.onOpenOutput,
    this.onShareOutput,
    this.onInspectError,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBgSecondary : AppColors.lightBg;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 460;
        final canEdit = job.status != JobStatus.converting;

        final controls = <Widget>[
          if (job.isVideo && onResolutionChanged != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: border, width: 0.5),
                  borderRadius: BorderRadius.circular(6),
                  color: isDark
                      ? AppColors.darkBgTertiary
                      : AppColors.lightBgSecondary,
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: job.resolution ?? 'Original',
                    isDense: true,
                    isExpanded: true,
                    style: AppTypography.caption
                        .copyWith(color: textPrimary, fontSize: 11),
                    items: ConversionJob.videoResolutions
                        .map((res) => DropdownMenuItem(
                              value: res,
                              child:
                                  Text(res == 'Original' ? 'Res: Auto' : res),
                            ))
                        .toList(),
                    onChanged: canEdit
                        ? (v) {
                            if (v != null) onResolutionChanged!(v);
                          }
                        : null,
                  ),
                ),
              ),
            ),
          if (job.availableFormats.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: border, width: 0.5),
                  borderRadius: BorderRadius.circular(6),
                  color: isDark
                      ? AppColors.darkBgTertiary
                      : AppColors.lightBgSecondary,
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: job.targetFormat != null &&
                            job.availableFormats.contains(job.targetFormat)
                        ? job.targetFormat
                        : job.availableFormats.first,
                    isDense: true,
                    isExpanded: true,
                    style: AppTypography.caption.copyWith(color: textPrimary),
                    items: job.availableFormats
                        .map((f) =>
                            DropdownMenuItem(value: f, child: Text('→ $f')))
                        .toList(),
                    onChanged: canEdit
                        ? (v) {
                            if (v != null) onFormatChanged(v);
                          }
                        : null,
                  ),
                ],
              ),
              if (isCompact && controls.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: controls,
                ),
              ),
            ),
        ];

        final statusActions = <Widget>[
          if (!Platform.isAndroid &&
              FfmpegProcessRunner.isDebugMode &&
              job.processPid != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.darkBgTertiary
                    : AppColors.lightBgTertiary,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'PID ${job.processPid}',
                style: AppTypography.caption
                    .copyWith(color: textTertiary, fontSize: 10),
              ),
            ),
          if (job.status == JobStatus.done && onOpenOutput != null)
            IconButton(
              onPressed: onOpenOutput,
              tooltip: 'Open output',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.open_in_new_rounded,
                  size: 16, color: AppColors.teal),
            ),
          if (job.status == JobStatus.done && onShareOutput != null)
            IconButton(
              onPressed: onShareOutput,
              tooltip: 'Share output',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.share_outlined, size: 16, color: textSecondary),
            ),
          if (job.status == JobStatus.failed && onRetry != null)
            IconButton(
              onPressed: onRetry,
              tooltip: 'Retry',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.refresh_rounded,
                  size: 16, color: AppColors.teal),
            ),
          _StatusDot(status: job.status),
          IconButton(
            onPressed: canEdit ? onRemove : null,
            tooltip: 'Remove',
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.close,
                size: 16, color: canEdit ? textTertiary : border),
          ),
        ];

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(
              color: job.status == JobStatus.failed
                  ? const Color(0xFFE24B4A).withValues(alpha: 0.6)
                  : border,
              width: 0.5,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _FilePill(ext: job.extension),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          job.fileName,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.body.copyWith(
                            color: textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (job.fileSize.isNotEmpty)
                          Text(
                            job.fileSize,
                            style: AppTypography.caption.copyWith(
                              color: textTertiary,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!isCompact && controls.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ...controls.expand((w) => [w, const SizedBox(width: 6)]),
                  ],
                  ...statusActions,
                ],
              ),
              if (isCompact && controls.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: controls,
                ),
              ],
              if (job.status == JobStatus.converting) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: job.progress > 0 ? job.progress : null,
                          minHeight: 4,
                          backgroundColor: border,
                          color: AppColors.teal,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      job.progress > 0
                          ? '${(job.progress * 100).round()}%'
                          : '...',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.teal,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
              if (job.status == JobStatus.failed &&
                  job.errorMessage != null) ...[
                const SizedBox(height: 6),
                InkWell(
                  onTap: onInspectError,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      'Failed: ${job.errorMessage} (tap to inspect)',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.copyWith(
                        color: const Color(0xFFE24B4A),
                      ),
                    ),
                  ),
                ),
              ],
              if (job.status == JobStatus.done &&
                  job.outputDisplayPath != null &&
                  job.outputDisplayPath!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Saved to ${job.outputDisplayPath}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.teal,
                    fontSize: 10,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _FilePill extends StatelessWidget {
  final String ext;
  const _FilePill({required this.ext});

  @override
  Widget build(BuildContext context) {
    final colors = _pillColors(ext);
    return Container(
      width: 36,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors[0],
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        ext.length > 4 ? ext.substring(0, 4) : ext,
        style: TextStyle(
            fontSize: 9, fontWeight: FontWeight.w600, color: colors[1]),
      ),
    );
  }

  List<Color> _pillColors(String ext) {
    switch (ext.toLowerCase()) {
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'webp':
      case 'bmp':
      case 'heic':
      case 'svg':
        return const [AppColors.imgBg, AppColors.imgFg];
      case 'pdf':
        return const [AppColors.pdfBg, AppColors.pdfFg];
      case 'docx':
      case 'doc':
      case 'md':
      case 'html':
      case 'txt':
        return const [AppColors.docBg, AppColors.docFg];
      case 'csv':
      case 'xlsx':
      case 'json':
        return const [AppColors.csvBg, AppColors.csvFg];
      case 'mp4':
      case 'avi':
      case 'mkv':
      case 'webm':
      case 'mov':
      case '3gp':
      case 'recordly':
        return const [AppColors.vidBg, AppColors.vidFg];
      default:
        return const [AppColors.lightBgTertiary, AppColors.lightTextSecondary];
    }
  }
}

class _StatusDot extends StatelessWidget {
  final JobStatus status;
  const _StatusDot({required this.status});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = switch (status) {
      JobStatus.waiting =>
        isDark ? AppColors.darkBorder : AppColors.lightBorder,
      JobStatus.converting => const Color(0xFFEF9F27),
      JobStatus.done => AppColors.teal,
      JobStatus.failed => const Color(0xFFE24B4A),
      JobStatus.cancelled =>
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary,
    };
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
