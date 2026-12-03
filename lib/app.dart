// || श्री ||

/// The main application widget for Vaivart.
///
/// Configures [MaterialApp] theming, persistent state across tabs via
/// [IndexedStack], adaptive Material 3 navigation on mobile/tablet
/// ([NavigationBar] / [NavigationRail]), desktop [AppSidebar], and
/// Android share-intent / foreground batch controller wiring.
library;

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core/constants/app_colors.dart';
import 'core/constants/app_typography.dart';
import 'core/converters/ffmpeg_process_runner.dart';
import 'core/engine/engine_config.dart';
import 'core/engine/update_checker_service.dart';
import 'core/services/conversion_queue_controller.dart';
import 'core/services/memory_optimizer.dart';
import 'features/compression/compression_screen.dart';
import 'features/converter/converter_screen.dart';
import 'features/history/history_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/pdf_tools/pdf_tools_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/video_tools/merge/video_merge_screen.dart';
import 'shared/widgets/app_sidebar.dart';

class FileConverterApp extends StatelessWidget {
  final bool? isMobilePlatformOverride;
  final ConversionQueueController? queueController;

  const FileConverterApp({
    super.key,
    this.isMobilePlatformOverride,
    this.queueController,
  });

  static final ThemeData _lightTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: AppColors.lightBg,
    colorScheme: const ColorScheme.light(
      primary: AppColors.teal,
      surface: AppColors.lightBgSecondary,
    ),
    textTheme: AppTypography.applyTo(ThemeData.light().textTheme),
    dividerColor: AppColors.lightBorder,
  );

  static final ThemeData _darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AppColors.darkBg,
    colorScheme: const ColorScheme.dark(
      primary: AppColors.teal,
      surface: AppColors.darkBgSecondary,
    ),
    textTheme: AppTypography.applyTo(ThemeData.dark().textTheme),
    dividerColor: AppColors.darkBorder,
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vaivart',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      home: MainShell(
        isMobilePlatformOverride: isMobilePlatformOverride,
        queueController: queueController,
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  final bool? isMobilePlatformOverride;
  final ConversionQueueController? queueController;

  const MainShell({
    super.key,
    this.isMobilePlatformOverride,
    this.queueController,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  SidebarItem _selected = SidebarItem.converter;
  late bool _onboarded;
  late final ConversionQueueController _queueController;
  late final bool _ownsQueueController;
  final ValueNotifier<int> _pdfTabController = ValueNotifier<int>(0);

  bool get _isMobilePlatform =>
      widget.isMobilePlatformOverride ?? (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _onboarded = EngineConfig.isOnboardedSync();
    _ownsQueueController = widget.queueController == null;
    _queueController = widget.queueController ?? ConversionQueueController();

    _queueController.onIncomingSharedFiles = (paths) {
      if (!mounted) return;
      setState(() => _selected = SidebarItem.converter);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
              'Added ${paths.length} shared file${paths.length == 1 ? '' : 's'} to queue'),
          duration: const Duration(seconds: 3),
        ),
      );
    };

    _queueController.onStatusMessage = (msg, {bool isError = false}) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? const Color(0xFFE24B4A) : null,
          duration: Duration(seconds: isError ? 5 : 3),
        ),
      );
    };

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_onboarded) return;
      unawaited(_queueController.checkInitialSharedFiles());
      if (!_isMobilePlatform) {
        unawaited(_checkForToolUpdates());
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pdfTabController.dispose();
    _queueController.onIncomingSharedFiles = null;
    _queueController.onStatusMessage = null;
    if (_ownsQueueController) {
      _queueController.dispose();
    }
    if (!_isMobilePlatform) {
      FfmpegProcessRunner.killAll();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      MemoryOptimizer.trim(force: true);
    }
  }

  Future<void> _checkForToolUpdates() async {
    try {
      final updates = await UpdateCheckerService.checkForUpdates();
      final available =
          updates.where((u) => u.updateAvailable && u.isInstalled).toList();
      if (available.isEmpty || !mounted) return;

      final names = available.map((u) {
        final from = u.installedVersion ?? '?';
        return '${u.toolName} ($from → ${u.latestVersion})';
      }).join(', ');

      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Update available: $names. Go to Settings to update.'),
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Settings',
            textColor: AppColors.tealLight,
            onPressed: () {
              if (!mounted) return;
              setState(() => _selected = SidebarItem.settings);
            },
          ),
        ),
      );
    } catch (_) {
      // Silently ignore — update check is non-critical
    }
  }

  void _selectSidebarItem(SidebarItem item) {
    if (item == SidebarItem.pdfMerge) {
      _pdfTabController.value = 0;
    } else if (item == SidebarItem.pdfSplit) {
      _pdfTabController.value = 1;
    }
    setState(() => _selected = item);
  }

  int get _stackIndex {
    return switch (_selected) {
      SidebarItem.converter => 0,
      SidebarItem.batch => 0,
      SidebarItem.pdfMerge => 1,
      SidebarItem.pdfSplit => 1,
      SidebarItem.videoMerge => 2,
      SidebarItem.history => 3,
      SidebarItem.settings => 4,
      SidebarItem.compression => _isMobilePlatform ? 4 : 5,
    };
  }

  static const _mobileDestinations = [
    (
      item: SidebarItem.converter,
      icon: Icons.swap_horiz_rounded,
      selectedIcon: Icons.swap_horiz_rounded,
      label: 'Convert',
    ),
    (
      item: SidebarItem.pdfMerge,
      icon: Icons.picture_as_pdf_outlined,
      selectedIcon: Icons.picture_as_pdf_rounded,
      label: 'PDF',
    ),
    (
      item: SidebarItem.videoMerge,
      icon: Icons.movie_creation_outlined,
      selectedIcon: Icons.movie_creation_rounded,
      label: 'Video',
    ),
    (
      item: SidebarItem.history,
      icon: Icons.history_rounded,
      selectedIcon: Icons.history_rounded,
      label: 'History',
    ),
    (
      item: SidebarItem.settings,
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
      label: 'Settings',
    ),
  ];

  int get _mobileNavIndex {
    final normalized = switch (_selected) {
      SidebarItem.batch => SidebarItem.converter,
      SidebarItem.pdfSplit => SidebarItem.pdfMerge,
      SidebarItem.compression => SidebarItem.settings,
      _ => _selected,
    };
    final idx = _mobileDestinations.indexWhere((d) => d.item == normalized);
    return idx < 0 ? 0 : idx;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final navBg =
        isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;
    final overlayStyle = (isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark)
        .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    if (!_onboarded) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: OnboardingScreen(
          isAndroidOverride: widget.isMobilePlatformOverride,
          onDone: () {
            setState(() => _onboarded = true);
            unawaited(_queueController.checkInitialSharedFiles());
          },
        ),
      );
    }

    final stack = IndexedStack(
      index: _stackIndex,
      children: [
        ConverterScreen(controller: _queueController),
        PdfToolsScreen(tabController: _pdfTabController),
        const VideoMergeScreen(),
        const HistoryScreen(),
        SettingsScreen(isAndroidOverride: widget.isMobilePlatformOverride),
        if (!_isMobilePlatform) const CompressionScreen(),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 600;

          if (isNarrow) {
            return Scaffold(
              body: SafeArea(bottom: false, child: stack),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _mobileNavIndex,
                backgroundColor: navBg,
                indicatorColor: AppColors.teal.withValues(alpha: 0.18),
                onDestinationSelected: (i) =>
                    _selectSidebarItem(_mobileDestinations[i].item),
                destinations: _mobileDestinations
                    .map(
                      (d) => NavigationDestination(
                        icon: Icon(d.icon),
                        selectedIcon: Icon(d.selectedIcon, color: AppColors.teal),
                        label: d.label,
                      ),
                    )
                    .toList(),
              ),
            );
          }

          if (_isMobilePlatform) {
            return Scaffold(
              body: SafeArea(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _mobileNavIndex,
                      backgroundColor: navBg,
                      labelType: NavigationRailLabelType.all,
                      indicatorColor: AppColors.teal.withValues(alpha: 0.18),
                      onDestinationSelected: (i) =>
                          _selectSidebarItem(_mobileDestinations[i].item),
                      destinations: _mobileDestinations
                          .map(
                            (d) => NavigationRailDestination(
                              icon: Icon(d.icon),
                              selectedIcon:
                                  Icon(d.selectedIcon, color: AppColors.teal),
                              label: Text(d.label),
                            ),
                          )
                          .toList(),
                    ),
                    VerticalDivider(
                      width: 0.5,
                      thickness: 0.5,
                      color:
                          isDark ? AppColors.darkBorder : AppColors.lightBorder,
                    ),
                    Expanded(child: stack),
                  ],
                ),
              ),
            );
          }

          // Desktop (>= 600dp): traditional sidebar layout
          return Scaffold(
            body: Row(
              children: [
                AppSidebar(
                  selected: _selected,
                  onSelect: _selectSidebarItem,
                ),
                Expanded(child: stack),
              ],
            ),
          );
        },
      ),
    );
  }
}
