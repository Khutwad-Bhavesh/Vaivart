import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/engine/binary_downloader_service.dart';
import '../../core/engine/engine_config.dart';
import '../../core/engine/tool_resolver.dart';
import '../../core/services/android_bridge.dart';
import '../../core/services/output_service.dart';

class OnboardingScreen extends StatefulWidget {
  final VoidCallback onDone;
  final bool? isAndroidOverride;

  const OnboardingScreen({
    super.key,
    required this.onDone,
    this.isAndroidOverride,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _selected = -1;
  bool _isScanning = true;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  String _downloadStatus = '';
  String? _downloadError;
  List<ToolStatus> _detectedTools = [];
  bool _busyAndroidAction = false;

  bool get _isAndroid => widget.isAndroidOverride ?? Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    _scanSystemTools();
  }

  Future<void> _scanSystemTools() async {
    final tools = await ToolResolver.checkAllTools(
      isAndroidOverride: widget.isAndroidOverride,
    );
    if (!mounted) return;
    setState(() {
      _detectedTools = tools;
      _isScanning = false;
      if (_isAndroid || tools.hasAnyConverter) {
        _selected = 1; // Powerful / Native default
      } else {
        _selected = 0; // Lightweight if no desktop system tools found
      }
    });
  }

  List<Map<String, String>> get _engines {
    return [
      {
        'title': 'Lightweight',
        'sub': 'Dart-only libs. Images, PDF, CSV, Markdown.',
        'size': '~50MB install',
        'icon': '⚡',
      },
      {
        'title': 'Powerful',
        'sub': 'Bundles ffmpeg + LibreOffice. Full format support.',
        'size': '~200MB install',
        'icon': '🔧',
      },
      {
        'title': 'Manual',
        'sub': "I'll install ffmpeg and LibreOffice myself.",
        'size': 'Smallest install',
        'icon': '🎛️',
      },
    ];
  }

  Future<void> _confirm() async {
    if (_isAndroid) {
      await _finishOnboarding(EngineType.powerful.index);
      return;
    }
    if (_selected == -1) return;

    // Check if Powerful engine is selected and binary needs downloading on desktop
    if (_selected == 1 && !_detectedTools.hasFfmpeg) {
      final isAlreadyDownloaded =
          await BinaryDownloaderService.isToolDownloaded('ffmpeg');
      if (!isAlreadyDownloaded) {
        await _startToolDownload('ffmpeg');
        return;
      }
    }

    await _finishOnboarding(_selected);
  }

  Future<void> _startToolDownload(String toolName) async {
    setState(() {
      _isDownloading = true;
      _downloadError = null;
      _downloadProgress = 0.05;
      _downloadStatus = 'Initializing download...';
    });

    try {
      await BinaryDownloaderService.downloadTool(
        toolName: toolName,
        onProgress: (progress, status) {
          if (!mounted) return;
          setState(() {
            _downloadProgress = progress;
            _downloadStatus = status;
          });
        },
      );

      if (!mounted) return;
      await _finishOnboarding(_selected);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadError = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _finishOnboarding(int engineIndex) async {
    await EngineConfig.setEngine(EngineType.values[engineIndex]);
    await EngineConfig.setOnboarded(true);
    if (!mounted) return;
    widget.onDone();
  }

  Future<void> _pickSafFolder() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.pickSafOutputFolder();
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Future<void> _resetSafFolder() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.clearCustomOutputFolder();
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Future<void> _requestLegacyStorage() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.ensureLegacyWritePermission();
      await AndroidBridge.refreshCapabilities();
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Future<void> _requestMediaPermission() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.requestMediaLibraryPermission();
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBg : AppColors.lightBg;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: _isAndroid
                  ? _buildAndroidOnboarding(
                      isDark: isDark,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      textTertiary: textTertiary,
                      border: border,
                    )
                  : _buildDesktopOnboarding(
                      isDark: isDark,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      textTertiary: textTertiary,
                      border: border,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAndroidOnboarding({
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required Color textTertiary,
    required Color border,
  }) {
    final cardBg =
        isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;
    final caps = AndroidBridge.capabilities;
    final needsLegacyPerm = AndroidBridge.sdkInt == 28 &&
        AndroidBridge.safUri == null &&
        !(caps?.hasLegacyWritePermission ?? false);
    final showMediaScan = caps?.allowMediaLibraryScan ?? false;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'VAIVART FOR ANDROID',
          style: AppTypography.label.copyWith(
            color: AppColors.teal,
            letterSpacing: 0.1,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Convert everything offline.',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            color: textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Powered natively by Android Media3, LAME MP3, libFLAC, ImageDecoder, and PdfRenderer. Zero cloud uploads.',
          style: AppTypography.body.copyWith(color: textSecondary),
        ),
        const SizedBox(height: 20),

        // Native capabilities summary card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardBg,
            border: Border.all(color: border, width: 0.5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.verified_outlined,
                      size: 18, color: AppColors.teal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'On-device native codecs ready',
                      style: AppTypography.label.copyWith(
                        color: textPrimary,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '• Video & Merge: MP4, MOV, WebM, 3GP, GIF (hardware accelerated)\n'
                '• Audio: MP3, FLAC, M4A, WAV, AAC, OPUS/OGG\n'
                '• Images & PDF: JPG, PNG, WEBP, HEIC, SVG, PDF Merge/Split/Render',
                style: AppTypography.caption
                    .copyWith(color: textSecondary, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Output destination card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardBg,
            border: Border.all(color: border, width: 0.5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Output destination',
                style: AppTypography.label
                    .copyWith(color: textPrimary, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                'Currently: ${OutputService.getDisplayOutputLocation()}',
                style: AppTypography.caption.copyWith(color: AppColors.teal),
              ),
              const SizedBox(height: 4),
              Text(
                'Files save to Downloads/Vaivart by default so you can view them in any file manager.',
                style: AppTypography.caption.copyWith(color: textTertiary),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busyAndroidAction ? null : _pickSafFolder,
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('Choose Custom Folder'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: textPrimary,
                      side: BorderSide(color: border),
                    ),
                  ),
                  if (AndroidBridge.safUri != null)
                    TextButton(
                      onPressed: _busyAndroidAction ? null : _resetSafFolder,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      child: const Text('Reset to Downloads/Vaivart'),
                    ),
                ],
              ),
            ],
          ),
        ),

        if (needsLegacyPerm) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border.all(color: AppColors.teal.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Android 9 storage permission',
                  style: AppTypography.label
                      .copyWith(color: textPrimary, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  'Grant storage access to save directly into Downloads/Vaivart (or pick a custom SAF folder above).',
                  style: AppTypography.caption.copyWith(color: textSecondary),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busyAndroidAction ? null : _requestLegacyStorage,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide(color: border),
                  ),
                  child: const Text('Grant Downloads Permission'),
                ),
              ],
            ),
          ),
        ],

        if (showMediaScan) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border.all(color: border, width: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Optional gallery access (GitHub edition)',
                  style: AppTypography.label
                      .copyWith(color: textPrimary, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  'System Photo Picker always works without permissions. Grant Media Library access only if you want direct gallery browsing.',
                  style: AppTypography.caption.copyWith(color: textTertiary),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: (caps?.hasMediaLibraryPermission == true ||
                          _busyAndroidAction)
                      ? null
                      : _requestMediaPermission,
                  icon: Icon(
                    caps?.hasMediaLibraryPermission == true
                        ? Icons.check_circle_outline
                        : Icons.photo_library_outlined,
                    size: 16,
                  ),
                  label: Text(
                    caps?.hasMediaLibraryPermission == true
                        ? 'Media access granted'
                        : 'Allow Media Access (Optional)',
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide(color: border),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _busyAndroidAction ? null : _confirm,
            style: TextButton.styleFrom(
              backgroundColor: AppColors.teal,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(
              'Get Started',
              style: AppTypography.label.copyWith(
                color: AppColors.tealLight,
                fontSize: 14,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopOnboarding({
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required Color textTertiary,
    required Color border,
  }) {
    final installedTools = _detectedTools.installedTools;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Vaivart',
            style: AppTypography.label
                .copyWith(color: AppColors.teal, letterSpacing: 0.1)),
        const SizedBox(height: 12),
        Text('How should it work?',
            style: TextStyle(
                fontSize: 24, fontWeight: FontWeight.w600, color: textPrimary)),
        const SizedBox(height: 6),
        Text('You can change this anytime in settings.',
            style: AppTypography.body.copyWith(color: textTertiary)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color:
                isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary,
            border: Border.all(color: border, width: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (_isScanning) ...[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.teal),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Scanning system for conversion tools...',
                      style:
                          AppTypography.caption.copyWith(color: textSecondary)),
                ),
              ] else if (installedTools.isNotEmpty) ...[
                const Icon(Icons.check_circle_rounded,
                    size: 18, color: AppColors.teal),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Detected ${installedTools.length} tool${installedTools.length > 1 ? 's' : ''} on your system:',
                        style: AppTypography.caption.copyWith(
                            color: textPrimary, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: installedTools.map((t) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.teal.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              t.name,
                              style: AppTypography.caption.copyWith(
                                  color: AppColors.teal,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Icon(Icons.info_outline_rounded, size: 18, color: textTertiary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No pre-installed system tools detected. Select Lightweight or download tools below.',
                    style: AppTypography.caption.copyWith(color: textSecondary),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_isDownloading || _downloadError != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.darkBgSecondary
                  : AppColors.lightBgSecondary,
              border: Border.all(
                color: _downloadError != null
                    ? const Color(0xFFE24B4A)
                    : AppColors.teal,
                width: 1,
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _downloadError != null
                          ? Icons.error_outline_rounded
                          : Icons.cloud_download_rounded,
                      size: 20,
                      color: _downloadError != null
                          ? const Color(0xFFE24B4A)
                          : AppColors.teal,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _downloadError != null
                            ? 'Download Failed'
                            : _downloadStatus,
                        style: AppTypography.label
                            .copyWith(color: textPrimary, fontSize: 13),
                      ),
                    ),
                    if (_isDownloading)
                      Text(
                        '${(_downloadProgress * 100).toStringAsFixed(0)}%',
                        style: AppTypography.caption.copyWith(
                            color: AppColors.teal, fontWeight: FontWeight.w600),
                      ),
                  ],
                ),
                if (_isDownloading) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _downloadProgress,
                      minHeight: 6,
                      backgroundColor: border,
                      color: AppColors.teal,
                    ),
                  ),
                ],
                if (_downloadError != null) ...[
                  const SizedBox(height: 8),
                  Text(_downloadError!,
                      style: AppTypography.caption
                          .copyWith(color: const Color(0xFFE24B4A))),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton(
                        onPressed: () => _startToolDownload('ffmpeg'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.teal,
                          foregroundColor: AppColors.tealLight,
                          elevation: 0,
                        ),
                        child: const Text('Retry Download'),
                      ),
                      OutlinedButton(
                        onPressed: () => _finishOnboarding(0),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: border),
                        ),
                        child: Text('Continue with Lightweight',
                            style: TextStyle(color: textSecondary)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        ...List.generate(_engines.length, (i) {
          final e = _engines[i];
          final isSelected = _selected == i;
          final isRecommended = installedTools.isNotEmpty && (i == 1 || i == 2);

          return GestureDetector(
            onTap:
                _isDownloading ? null : () => setState(() => _selected = i),
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isSelected
                    ? (isDark
                        ? AppColors.darkBgSecondary
                        : AppColors.lightBgSecondary)
                    : Colors.transparent,
                border: Border.all(
                    color: isSelected ? AppColors.teal : border,
                    width: isSelected ? 1.5 : 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Text(e['icon']!, style: const TextStyle(fontSize: 22)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text(e['title']!,
                                style: AppTypography.label.copyWith(
                                    color: textPrimary, fontSize: 13)),
                            if (isRecommended)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color:
                                      AppColors.teal.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'Recommended',
                                  style: AppTypography.caption.copyWith(
                                      color: AppColors.teal,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(e['sub']!,
                            style: AppTypography.caption
                                .copyWith(color: textSecondary)),
                      ],
                    ),
                  ),
                  Text(e['size']!,
                      style:
                          AppTypography.caption.copyWith(color: textTertiary)),
                ],
              ),
            ),
          );
        }),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: (_selected == -1 || _isDownloading) ? null : _confirm,
            style: TextButton.styleFrom(
              backgroundColor:
                  (_selected == -1 || _isDownloading) ? border : AppColors.teal,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            child: _isDownloading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.tealLight),
                  )
                : Text('Continue',
                    style: AppTypography.label.copyWith(
                        color: _selected == -1
                            ? textTertiary
                            : AppColors.tealLight)),
          ),
        ),
      ],
    );
  }
}
