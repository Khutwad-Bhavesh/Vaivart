import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Executes external FFmpeg commands as tracked child processes.
///
/// In debug mode (`assert`-enabled builds), exposes and logs the spawned OS PID
/// for each job so developers can inspect or diagnose abrupt failures.
class FfmpegProcessRunner {
  FfmpegProcessRunner._();

  /// Maximum stderr tail retained in memory to prevent unbounded buffer growth.
  static const int _maxStderrChars = 8192;

  static final Map<int, Process> _activeProcesses = {};

  /// Optional override so CLI/TUI (`--debug` / `VAIVART_DEBUG=1`) can enable
  /// PID tracking even when Dart assertions are disabled.
  static bool debugOverride = false;

  static final bool _envDebug = () {
    final val = Platform.environment['VAIVART_DEBUG']?.toLowerCase();
    return val == '1' || val == 'true';
  }();

  /// Optional logger hook (wired to `debugPrint` by the Flutter GUI).
  static void Function(String message)? debugLogger;

  /// Evaluates to `true` in debug builds (`assert` enabled), `--debug`, or `VAIVART_DEBUG=1`.
  static bool get isDebugMode {
    if (debugOverride || _envDebug) return true;
    var debug = false;
    assert(() {
      debug = true;
      return true;
    }());
    return debug;
  }

  /// Active child FFmpeg process IDs currently executing.
  static List<int> get activePids => _activeProcesses.keys.toList(growable: false);

  static void _logDebug(String message) {
    if (!isDebugMode) return;
    final logger = debugLogger;
    if (logger != null) {
      logger(message);
    } else {
      stderr.writeln(message);
    }
  }

  /// Spawns `ffmpeg` using [Process.start], drains stdout, retains a bounded
  /// stderr tail, and reports the child PID in debug mode.
  static Future<void> run({
    required String ffmpegPath,
    required List<String> args,
    required String errorPrefix,
    void Function(int pid)? onPid,
  }) async {
    final process = await Process.start(ffmpegPath, args);
    final pid = process.pid;
    _activeProcesses[pid] = process;

    if (isDebugMode) {
      _logDebug('[vaivart:debug] ffmpeg job started (pid: $pid)');
      onPid?.call(pid);
    }

    final stderrTail = StringBuffer();
    try {
      final stdoutDone = process.stdout.drain<void>();
      final stderrDone = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .forEach((chunk) {
        stderrTail.write(chunk);
        if (stderrTail.length > _maxStderrChars * 2) {
          final text = stderrTail.toString();
          stderrTail
            ..clear()
            ..write(text.substring(text.length - _maxStderrChars));
        }
      });

      final results = await Future.wait<dynamic>([
        process.exitCode,
        stdoutDone,
        stderrDone,
      ]);
      final exitCode = results[0] as int;

      if (exitCode != 0) {
        final rawErr = stderrTail.toString();
        final trimmedErr = rawErr.length > _maxStderrChars
            ? rawErr.substring(rawErr.length - _maxStderrChars)
            : rawErr;

        if (isDebugMode) {
          _logDebug(
              '[vaivart:debug] ffmpeg pid $pid exited with code $exitCode');
          throw Exception(
              '$errorPrefix (pid: $pid, exitCode: $exitCode): $trimmedErr');
        }
        throw Exception('$errorPrefix: $trimmedErr');
      }
    } finally {
      _activeProcesses.remove(pid);
    }
  }

  /// Terminates any still-running FFmpeg child processes tracked by this runner.
  static void killAll() {
    for (final process in _activeProcesses.values.toList()) {
      try {
        process.kill();
      } catch (_) {}
    }
    _activeProcesses.clear();
  }
}
