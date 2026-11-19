// || श्री ||

/// The main application widget for Vaivart Desktop.
///
/// This module configures the [MaterialApp] and its primary shell,
/// handling navigation via the [AppSidebar] and routing to all major features.
library;

import 'package:flutter/material.dart';
import 'core/constants/app_colors.dart';
import 'core/constants/app_typography.dart';
import 'core/converters/ffmpeg_process_runner.dart';
import 'core/engine/engine_config.dart';
import 'core/engine/update_checker_service.dart';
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
  const FileConverterApp({super.key});

  static final ThemeData _lightTheme = ThemeData(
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
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  SidebarItem _selected = SidebarItem.converter;
  late bool _onboarded;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _onboarded = EngineConfig.isOnboardedSync();
    if (_onboarded) {
      _checkForToolUpdates();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FfmpegProcessRunner.killAll();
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

      ScaffoldMessenger.of(context).showSnackBar(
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

  Widget _buildScreen() {
    return switch (_selected) {
      SidebarItem.converter => const ConverterScreen(),
      SidebarItem.batch => const ConverterScreen(),
      SidebarItem.pdfMerge => const PdfToolsScreen(),
      SidebarItem.pdfSplit => const PdfToolsScreen(),
      SidebarItem.videoMerge => const VideoMergeScreen(),
      SidebarItem.history => const HistoryScreen(),
      SidebarItem.settings => const SettingsScreen(),
      SidebarItem.compression => const CompressionScreen(),
    };
  }

  // Bottom nav items for mobile — 5 concise tabs including Video Merge
  static const _bottomNavItems = [
    BottomNavigationBarItem(
        icon: Icon(Icons.swap_horiz_rounded), label: 'Convert'),
    BottomNavigationBarItem(
        icon: Icon(Icons.picture_as_pdf_outlined), label: 'PDF'),
    BottomNavigationBarItem(
        icon: Icon(Icons.video_library_outlined), label: 'Video'),
    BottomNavigationBarItem(
        icon: Icon(Icons.history_rounded), label: 'History'),
    BottomNavigationBarItem(
        icon: Icon(Icons.settings_outlined), label: 'Settings'),
  ];

  static const _bottomNavMap = [
    SidebarItem.converter,
    SidebarItem.pdfMerge,
    SidebarItem.videoMerge,
    SidebarItem.history,
    SidebarItem.settings,
  ];

  int get _bottomNavIndex {
    final idx = _bottomNavMap.indexOf(_selected);
    return idx < 0 ? 0 : idx;
  }

  @override
  Widget build(BuildContext context) {
    if (!_onboarded) {
      return OnboardingScreen(
        onDone: () => setState(() => _onboarded = true),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;

        if (isMobile) {
          // Mobile: safe-area body + bottom navigation
          return Scaffold(
            body: SafeArea(child: _buildScreen()),
            bottomNavigationBar: BottomNavigationBar(
              currentIndex: _bottomNavIndex,
              onTap: (i) => setState(() => _selected = _bottomNavMap[i]),
              selectedItemColor: AppColors.teal,
              unselectedItemColor:
                  Theme.of(context).brightness == Brightness.dark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary,
              backgroundColor: Theme.of(context).brightness == Brightness.dark
                  ? AppColors.darkBgSecondary
                  : AppColors.lightBgSecondary,
              type: BottomNavigationBarType.fixed,
              items: _bottomNavItems,
            ),
          );
        }

        // Desktop/tablet: sidebar layout
        return Scaffold(
          body: Row(
            children: [
              AppSidebar(
                selected: _selected,
                onSelect: (item) => setState(() => _selected = item),
              ),
              Expanded(child: _buildScreen()),
            ],
          ),
        );
      },
    );
  }
}
