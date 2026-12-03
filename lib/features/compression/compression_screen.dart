import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/services/android_bridge.dart';

class CompressionScreen extends StatefulWidget {
  const CompressionScreen({super.key});

  @override
  State<CompressionScreen> createState() => _CompressionScreenState();
}

class _CompressionScreenState extends State<CompressionScreen> {
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _checkAndRedirect();
  }

  Future<String?> _findWinrar() async {
    if (Platform.isAndroid || Platform.isIOS) return null;
    if (Platform.isWindows) {
      const candidates = [
        r'C:\Program Files\WinRAR\WinRAR.exe',
        r'C:\Program Files (x86)\WinRAR\WinRAR.exe',
      ];
      for (final path in candidates) {
        if (await File(path).exists()) return path;
      }
    }
    try {
      final cmd = Platform.isWindows ? 'where' : 'which';
      final result = await Process.run(cmd, ['winrar']);
      if (result.exitCode == 0) {
        final resolved = result.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((l) => l.trim())
            .firstWhere((l) => l.isNotEmpty, orElse: () => '');
        if (resolved.isNotEmpty) return resolved;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _checkAndRedirect() async {
    if (Platform.isAndroid || Platform.isIOS) {
      _checked = true;
      return;
    }
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    setState(() => _checked = true);

    final winrarPath = await _findWinrar();
    if (!mounted) return;

    if (winrarPath != null) {
      _launch(winrarPath);
    }
  }

  Future<void> _launch(String command) async {
    try {
      if (command == 'web') {
        if (Platform.isAndroid) {
          await AndroidBridge.openUrl('https://www.win-rar.com');
        } else if (Platform.isWindows) {
          await Process.start(
              'cmd', ['/c', 'start', '', 'https://www.win-rar.com'],
              mode: ProcessStartMode.detached);
        } else if (Platform.isMacOS) {
          await Process.start('open', ['https://www.win-rar.com'],
              mode: ProcessStartMode.detached);
        } else {
          await Process.start('xdg-open', ['https://www.win-rar.com'],
              mode: ProcessStartMode.detached);
        }
      } else if (!Platform.isAndroid && !Platform.isIOS) {
        await Process.start(command, [], mode: ProcessStartMode.detached);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? AppColors.darkText : AppColors.lightText;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textTertiary =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final bg = isDark ? AppColors.darkBgSecondary : AppColors.lightBgSecondary;

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!_checked) ...[
                  const CircularProgressIndicator(
                      color: AppColors.teal, strokeWidth: 1.5),
                  const SizedBox(height: 20),
                  Text('Checking for compression tools...',
                      style: AppTypography.body.copyWith(color: textTertiary)),
                ] else ...[
                  // WinRAR tribute
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: bg,
                      border: Border.all(color: border, width: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        const Text('🏆', style: TextStyle(fontSize: 48)),
                        const SizedBox(height: 16),
                        Text(
                          'We don\'t do compression.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'WinRAR has been doing this for 30 years.\nOut of pure respect, we won\'t compete.',
                          textAlign: TextAlign.center,
                          style:
                              AppTypography.body.copyWith(color: textSecondary),
                        ),
                        const SizedBox(height: 24),
                        Divider(color: border, thickness: 0.5),
                        const SizedBox(height: 16),
                        Text(
                          'Please purchase WinRAR after your 40-day trial.',
                          textAlign: TextAlign.center,
                          style: AppTypography.caption.copyWith(
                            color: textTertiary,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton(
                            onPressed: () => _launch('web'),
                            style: TextButton.styleFrom(
                              backgroundColor: AppColors.teal,
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child: Text(
                              'Get WinRAR →',
                              style: AppTypography.label
                                  .copyWith(color: AppColors.tealLight),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No enemies. Just respect.',
                    style: AppTypography.caption.copyWith(color: textTertiary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
