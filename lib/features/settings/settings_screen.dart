import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/services/android_bridge.dart';
import '../../core/services/output_service.dart';
import '../../core/engine/tool_resolver.dart';
import '../../core/engine/engine_downloader.dart';
import '../../core/engine/binary_downloader_service.dart';
import '../../core/engine/update_checker_service.dart';
import '../../core/engine/engine_config.dart';

class SettingsScreen extends StatefulWidget {
  final bool? isAndroidOverride;

  const SettingsScreen({super.key, this.isAndroidOverride});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _engine = 0;
  String _outputDir = '';
  List<ToolStatus> _toolStatuses = [];
  PackageInstallCommand? _installCommand;
  bool _loadingTools = true;
  bool _copied = false;

  bool _isDownloadingTool = false;
  double _downloadProgress = 0.0;
  String _downloadStatus = '';
  List<ToolUpdateStatus> _updateStatuses = [];
  int _ffmpegBuildType = 0; // 0 = GPL, 1 = LGPL

  // Android-specific settings state
  int _pdfDpi = 200;
  bool _pdfBundleZip = false;
  bool _hardwareAccel = true;
  int _cacheUsageBytes = 0;
  bool _busyAndroidAction = false;

  bool get _isAndroid => widget.isAndroidOverride ?? Platform.isAndroid;

  final _engines = ['Lightweight', 'Powerful', 'Manual'];
  final _engineSubs = [
    'Pure Dart conversion engines, zero external dependencies (~50MB)',
    'Uses system / bundled ffmpeg & LibreOffice for heavy media & docs (~200MB)',
    'Uses custom executables from system PATH or local app bin folder',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_isAndroid) {
      final tools = await ToolResolver.checkAllTools(isAndroidOverride: true);
      final cacheBytes = await AndroidBridge.getCacheUsageBytes();
      await AndroidBridge.refreshCapabilities();
      if (!mounted) return;
      setState(() {
        _outputDir = OutputService.getDisplayOutputLocation();
        _pdfDpi = EngineConfig.getPdfRenderDpiSync();
        _pdfBundleZip = EngineConfig.getPdfBundleZipSync();
        _hardwareAccel = EngineConfig.getHardwareAccelSync();
        _toolStatuses = tools;
        _cacheUsageBytes = cacheBytes;
        _loadingTools = false;
      });
      return;
    }

    final engine = await EngineConfig.getEngine();
    final dir = await OutputService.getOutputDir();
    final command = await EngineDownloader.getRecommendedInstallCommand();
    if (!mounted) return;

    setState(() {
      _engine = engine.index;
      _outputDir = dir;
      _installCommand = command;
    });

    _loadFfmpegBuildType();
    _refreshTools();
  }

  Future<void> _loadFfmpegBuildType() async {
    final buildType = await EngineConfig.getFfmpegBuildType();
    if (!mounted) return;
    setState(() => _ffmpegBuildType = buildType.index);
  }

  Future<void> _refreshTools() async {
    setState(() => _loadingTools = true);
    if (_isAndroid) {
      await AndroidBridge.refreshCapabilities();
      final tools = await ToolResolver.checkAllTools(isAndroidOverride: true);
      final cacheBytes = await AndroidBridge.getCacheUsageBytes();
      if (!mounted) return;
      setState(() {
        _toolStatuses = tools;
        _cacheUsageBytes = cacheBytes;
        _outputDir = OutputService.getDisplayOutputLocation();
        _loadingTools = false;
      });
      return;
    }

    final tools = await ToolResolver.checkAllTools();
    final updates = await UpdateCheckerService.checkForUpdates();
    if (!mounted) return;
    setState(() {
      _toolStatuses = tools;
      _updateStatuses = updates;
      _loadingTools = false;
    });
  }

  Future<void> _downloadTool(String toolName) async {
    setState(() {
      _isDownloadingTool = true;
      _downloadProgress = 0.05;
      _downloadStatus = 'Starting download...';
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Download failed: ${e.toString().replaceAll("Exception: ", "")}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isDownloadingTool = false);
        _refreshTools();
      }
    }
  }

  Future<void> _setEngine(int val) async {
    await EngineConfig.setEngine(EngineType.values[val]);
    if (!mounted) return;
    setState(() => _engine = val);
  }

  Future<void> _setFfmpegBuildType(int val) async {
    if (val == _ffmpegBuildType) return;
    final previousBuild = FfmpegBuildType.values[_ffmpegBuildType];
    final newBuild = FfmpegBuildType.values[val];
    final isDownloaded =
        await BinaryDownloaderService.isToolDownloaded('ffmpeg');

    if (isDownloaded && mounted) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
          final textSecondary = isDark
              ? AppColors.darkTextSecondary
              : AppColors.lightTextSecondary;
          return AlertDialog(
            backgroundColor:
                isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary,
            title: Text('Switch FFmpeg Build?',
                style: TextStyle(
                    color: textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
            content: Text(
              'Switching build type requires re-downloading FFmpeg. The existing binary will be replaced.\n\nContinue?',
              style: TextStyle(color: textSecondary, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel', style: TextStyle(color: textSecondary)),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Re-download',
                    style: TextStyle(color: AppColors.teal)),
              ),
            ],
          );
        },
      );
      if (confirmed != true) return;
    }

    await EngineConfig.setFfmpegBuildType(newBuild);
    if (!mounted) return;
    setState(() => _ffmpegBuildType = val);

    if (isDownloaded) {
      // Delete old binary and version file, then re-download
      try {
        final binDir = await ToolResolver.getAppBinDir();
        final info = BinaryDownloaderService.getDownloadInfo('ffmpeg',
            buildType: previousBuild);
        if (info != null) {
          final oldBinary = File(p.join(binDir.path, info.binaryFileName));
          final oldVersion = File(p.join(binDir.path, 'ffmpeg.version.json'));
          if (await oldBinary.exists()) await oldBinary.delete();
          if (await oldVersion.exists()) await oldVersion.delete();
          ToolResolver.clearCache();
        }
      } catch (_) {}
      _downloadTool('ffmpeg');
    }
  }

  Future<void> _pickOutputDir() async {
    final result = await FilePicker.getDirectoryPath();
    if (result == null) return;
    await OutputService.setOutputDir(result);
    if (!mounted) return;
    setState(() => _outputDir = result);
  }

  void _copyCommand() {
    if (_installCommand == null) return;
    Clipboard.setData(ClipboardData(text: _installCommand!.command));
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _pickSafOutputDir() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.pickSafOutputFolder();
      if (!mounted) return;
      setState(() => _outputDir = OutputService.getDisplayOutputLocation());
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Future<void> _resetSafOutputDir() async {
    setState(() => _busyAndroidAction = true);
    try {
      await AndroidBridge.clearCustomOutputFolder();
      if (!mounted) return;
      setState(() => _outputDir = OutputService.getDisplayOutputLocation());
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Future<void> _clearAndroidCache() async {
    setState(() => _busyAndroidAction = true);
    try {
      final before = _cacheUsageBytes;
      final remaining = await AndroidBridge.clearTempCache();
      final freed = (before - remaining).clamp(0, before);
      if (!mounted) return;
      setState(() => _cacheUsageBytes = remaining);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            freed > 0
                ? 'Temp cache cleared (${_formatBytes(freed)} freed)'
                : 'Temp cache cleared',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAndroidAction = false);
    }
  }

  Widget _buildAndroidSettings(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;
    final caps = AndroidBridge.capabilities;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Settings',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(label: 'OUTPUT FOLDER', textTertiary: textTertiary),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _outputDir.isEmpty
                        ? OutputService.getDisplayOutputLocation()
                        : _outputDir,
                    style: AppTypography.body
                        .copyWith(color: textPrimary, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AndroidBridge.safUri != null
                        ? 'Saving to your chosen Storage Access Framework folder.'
                        : 'Default Android Downloads/Vaivart folder (visible in Files app).',
                    style: AppTypography.caption.copyWith(color: textTertiary),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed:
                            _busyAndroidAction ? null : _pickSafOutputDir,
                        icon: const Icon(Icons.folder_open_outlined, size: 16),
                        label: const Text('Choose Folder (SAF)'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          foregroundColor: textPrimary,
                          side: BorderSide(color: border),
                        ),
                      ),
                      if (AndroidBridge.safUri != null)
                        TextButton(
                          onPressed:
                              _busyAndroidAction ? null : _resetSafOutputDir,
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

            const SizedBox(height: 22),
            _SectionHeader(
                label: 'MEDIA & PDF PREFERENCES', textTertiary: textTertiary),
            const SizedBox(height: 8),
            Material(
              color: bg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: border, width: 0.5),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _hardwareAccel,
                    activeTrackColor: AppColors.teal,
                    title: Text(
                      'Hardware video acceleration',
                      style: AppTypography.label.copyWith(color: textPrimary),
                    ),
                    subtitle: Text(
                      'Use device MediaCodec hardware encoders when available.',
                      style: AppTypography.caption.copyWith(color: textTertiary),
                    ),
                    onChanged: (v) async {
                      await EngineConfig.setHardwareAccel(v);
                      if (mounted) setState(() => _hardwareAccel = v);
                    },
                  ),
                  Divider(color: border, height: 16, thickness: 0.5),
                  Text(
                    'PDF to Image render quality',
                    style: AppTypography.label.copyWith(color: textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [150, 200, 300].map((dpi) {
                      final active = _pdfDpi == dpi;
                      return ChoiceChip(
                        label: Text('$dpi DPI'),
                        selected: active,
                        selectedColor: AppColors.teal.withValues(alpha: 0.2),
                        labelStyle: AppTypography.caption.copyWith(
                          color: active ? AppColors.teal : textSecondary,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.normal,
                        ),
                        onSelected: (_) async {
                          await EngineConfig.setPdfRenderDpi(dpi);
                          if (mounted) setState(() => _pdfDpi = dpi);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _pdfBundleZip,
                    activeTrackColor: AppColors.teal,
                    title: Text(
                      'Bundle multi-page PDF renders as .zip',
                      style: AppTypography.label.copyWith(color: textPrimary),
                    ),
                    subtitle: Text(
                      'Instead of exporting one image per PDF page into Downloads.',
                      style: AppTypography.caption.copyWith(color: textTertiary),
                    ),
                    onChanged: (v) async {
                      await EngineConfig.setPdfBundleZip(v);
                      if (mounted) setState(() => _pdfBundleZip = v);
                    },
                  ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 22),
            _SectionHeader(
                label: 'STORAGE & CACHE', textTertiary: textTertiary),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Temporary cache usage',
                          style:
                              AppTypography.label.copyWith(color: textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_formatBytes(_cacheUsageBytes)} (staged & picked temp inputs)',
                          style: AppTypography.caption
                              .copyWith(color: textTertiary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busyAndroidAction ? null : _clearAndroidCache,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: textPrimary,
                      side: BorderSide(color: border),
                    ),
                    child: const Text('Clear Cache'),
                  ),
                ],
              ),
            ),

            if (caps?.allowMediaLibraryScan == true) ...[
              const SizedBox(height: 22),
              _SectionHeader(
                  label: 'MEDIA ACCESS (GITHUB BUILD)',
                  textTertiary: textTertiary),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: bg,
                  border: Border.all(color: border, width: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            caps?.hasMediaLibraryPermission == true
                                ? 'Media library permission granted'
                                : 'Media library permission not requested',
                            style: AppTypography.label
                                .copyWith(color: textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Optional shortcut permission; Photo Picker always works.',
                            style: AppTypography.caption
                                .copyWith(color: textTertiary),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: (caps?.hasMediaLibraryPermission == true ||
                              _busyAndroidAction)
                          ? null
                          : () async {
                              await AndroidBridge
                                  .requestMediaLibraryPermission();
                              if (mounted) setState(() {});
                            },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        side: BorderSide(color: border),
                      ),
                      child: Text(
                        caps?.hasMediaLibraryPermission == true
                            ? 'Granted'
                            : 'Allow',
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 22),
            Row(
              children: [
                _SectionHeader(
                    label: 'NATIVE ENGINE DIAGNOSTICS',
                    textTertiary: textTertiary),
                const Spacer(),
                IconButton(
                  onPressed: _loadingTools ? null : _refreshTools,
                  tooltip: 'Refresh diagnostics',
                  icon: Icon(Icons.refresh_rounded,
                      size: 18, color: textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: _loadingTools
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(
                        color: AppColors.teal,
                        minHeight: 2,
                      ),
                    )
                  : Column(
                      children: _toolStatuses.map((t) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: t.isInstalled
                                      ? AppColors.teal
                                      : textTertiary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t.name,
                                      style: AppTypography.label
                                          .copyWith(color: textPrimary),
                                    ),
                                    Text(
                                      t.path?.isNotEmpty == true
                                          ? '${t.category} • ${t.path}'
                                          : t.category,
                                      style: AppTypography.caption
                                          .copyWith(color: textTertiary),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            ),

            const SizedBox(height: 22),
            _SectionHeader(
                label: 'ARCHIVE / COMPRESSION', textTertiary: textTertiary),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Text('🏆', style: TextStyle(fontSize: 24)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Respect to WinRAR',
                          style: AppTypography.label
                              .copyWith(color: textPrimary),
                        ),
                        Text(
                          '30 years of compression excellence. Vaivart sticks to conversion.',
                          style: AppTypography.caption
                              .copyWith(color: textTertiary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () =>
                        AndroidBridge.openUrl('https://www.win-rar.com'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    child: const Text('Visit'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isAndroid) {
      return _buildAndroidSettings(context);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Settings',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: textPrimary)),
            const SizedBox(height: 24),
            _SectionHeader(
                label: 'CONVERSION ENGINE', textTertiary: textTertiary),
            const SizedBox(height: 10),
            ...List.generate(Platform.isAndroid ? 2 : _engines.length, (i) {
              final isSelected = _engine == i;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _setEngine(i),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? (isDark
                            ? AppColors.darkBgTertiary
                            : AppColors.lightBgTertiary)
                        : bg,
                    border: Border.all(
                        color: isSelected ? AppColors.teal : border,
                        width: isSelected ? 1 : 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_engines[i],
                                style: AppTypography.label
                                    .copyWith(color: textPrimary)),
                            const SizedBox(height: 2),
                            Text(_engineSubs[i],
                                style: AppTypography.caption
                                    .copyWith(color: textTertiary)),
                          ],
                        ),
                      ),
                      if (isSelected)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                              shape: BoxShape.circle, color: AppColors.teal),
                        ),
                    ],
                  ),
                ),
              );
            }),

            // FFmpeg Build Type section — desktop only (Android bundles FFmpegKit statically)
            if (!Platform.isAndroid && _engine != 0) ...[
              const SizedBox(height: 24),
              _SectionHeader(
                  label: 'FFMPEG BUILD TYPE', textTertiary: textTertiary),
              const SizedBox(height: 4),
              Text(
                Platform.isMacOS
                    ? 'macOS only has GPL builds available.'
                    : 'Choose which FFmpeg variant to use for media conversions.',
                style: AppTypography.caption.copyWith(color: textTertiary),
              ),
              if (!Platform.isMacOS) ...[
                const SizedBox(height: 10),
                ...[
                  {
                    'title': 'GPL',
                    'sub':
                        'Full codec support — x264, x265, libfdk-aac, libass. Larger download.',
                    'index': 0,
                  },
                  {
                    'title': 'LGPL',
                    'sub':
                        'Lighter build, fewer codecs. More permissive license.',
                    'index': 1,
                  },
                ].map((opt) {
                  final i = opt['index'] as int;
                  final isSelected = _ffmpegBuildType == i;
                  return GestureDetector(
                    onTap: _isDownloadingTool
                        ? null
                        : () => _setFfmpegBuildType(i),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark
                                ? AppColors.darkBgTertiary
                                : AppColors.lightBgTertiary)
                            : bg,
                        border: Border.all(
                            color: isSelected ? AppColors.teal : border,
                            width: isSelected ? 1 : 0.5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(opt['title'] as String,
                                    style: AppTypography.label
                                        .copyWith(color: textPrimary)),
                                const SizedBox(height: 2),
                                Text(opt['sub'] as String,
                                    style: AppTypography.caption
                                        .copyWith(color: textTertiary)),
                              ],
                            ),
                          ),
                          if (isSelected)
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.teal),
                            ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ],

            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _SectionHeader(
                    label: 'ENGINE DIAGNOSTICS & SYSTEM TOOLS',
                    textTertiary: textTertiary),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 16),
                  color: AppColors.teal,
                  tooltip: 'Re-scan system dependencies',
                  onPressed: _refreshTools,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: _loadingTools
                  ? const Center(
                      child: Padding(
                      padding: EdgeInsets.all(12.0),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_isDownloadingTool) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.darkBgTertiary
                                  : AppColors.lightBgTertiary,
                              border:
                                  Border.all(color: AppColors.teal, width: 0.5),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.cloud_download_rounded,
                                        size: 16, color: AppColors.teal),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(_downloadStatus,
                                          style: AppTypography.caption.copyWith(
                                              color: textPrimary,
                                              fontWeight: FontWeight.w600)),
                                    ),
                                    Text(
                                      '${(_downloadProgress * 100).toStringAsFixed(0)}%',
                                      style: AppTypography.caption.copyWith(
                                          color: AppColors.teal,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    value: _downloadProgress,
                                    minHeight: 4,
                                    backgroundColor: border,
                                    color: AppColors.teal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        ..._toolStatuses.map((t) {
                          final canDownload = !t.isInstalled &&
                              BinaryDownloaderService.getDownloadInfo(t.name) !=
                                  null;
                          final updateStatus = _updateStatuses
                              .cast<ToolUpdateStatus?>()
                              .firstWhere(
                                (u) => u?.toolName == t.name,
                                orElse: () => null,
                              );
                          final hasUpdate = updateStatus != null &&
                              updateStatus.updateAvailable &&
                              t.isInstalled;

                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4.0),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: t.isInstalled
                                        ? (hasUpdate
                                            ? Colors.amber
                                            : AppColors.teal)
                                        : Colors.orangeAccent,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  t.name,
                                  style: AppTypography.label
                                      .copyWith(color: textPrimary),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '(${t.category})',
                                  style: AppTypography.caption
                                      .copyWith(color: textTertiary),
                                ),
                                if (hasUpdate) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.amber.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'v${updateStatus.installedVersion ?? "?"} → v${updateStatus.latestVersion}',
                                      style: AppTypography.caption.copyWith(
                                          color: Colors.amber.shade700,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                                const SizedBox(width: 12),
                                if (hasUpdate && !_isDownloadingTool) ...[
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _downloadTool(t.name),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.amber
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(Icons.system_update_alt_rounded,
                                              size: 12,
                                              color: Colors.amber.shade700),
                                          const SizedBox(width: 4),
                                          Text('Update',
                                              style: AppTypography.caption
                                                  .copyWith(
                                                      color:
                                                          Colors.amber.shade700,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ] else if (canDownload &&
                                    !_isDownloadingTool) ...[
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _downloadTool(t.name),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: AppColors.teal
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.download_rounded,
                                              size: 12, color: AppColors.teal),
                                          const SizedBox(width: 4),
                                          Text('Download',
                                              style: AppTypography.caption
                                                  .copyWith(
                                                      color: AppColors.teal,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      t.isInstalled
                                          ? (t.path ?? 'Installed')
                                          : 'Not Found',
                                      style: AppTypography.caption.copyWith(
                                        color: t.isInstalled
                                            ? AppColors.teal
                                            : textTertiary,
                                        fontSize: 11,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        if (!Platform.isAndroid && _installCommand != null) ...[
                          const Divider(height: 20),
                          Text(
                            'Install missing tools for ${_installCommand!.osName}:',
                            style: AppTypography.caption.copyWith(
                                color: textSecondary,
                                fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.black26
                                  : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    _installCommand!.command,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: textPrimary,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: Icon(_copied ? Icons.check : Icons.copy,
                                      size: 14),
                                  color: AppColors.teal,
                                  onPressed: _copyCommand,
                                  tooltip: 'Copy command',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),

            const SizedBox(height: 24),
            _SectionHeader(
                label: 'OUTPUT DIRECTORY', textTertiary: textTertiary),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: border, width: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _outputDir.isEmpty ? 'Loading...' : _outputDir,
                          style: AppTypography.body
                              .copyWith(color: textPrimary, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (Platform.isAndroid) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Also mirrored to Downloads/Vaivart',
                            style: AppTypography.caption
                                .copyWith(color: textTertiary, fontSize: 10),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _pickOutputDir,
                    icon: const Icon(Icons.folder_open_outlined, size: 14),
                    label: const Text('Change'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: textPrimary,
                      side: BorderSide(color: border, width: 0.5),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      textStyle: AppTypography.caption,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final Color textTertiary;
  const _SectionHeader({required this.label, required this.textTertiary});

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: AppTypography.caption.copyWith(
          color: textTertiary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.08),
    );
  }
}
