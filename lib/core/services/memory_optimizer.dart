import 'dart:ffi';
import 'dart:io';

typedef _GetCurrentProcessNative = IntPtr Function();
typedef _GetCurrentProcessDart = int Function();
typedef _SetProcessWorkingSetSizeNative = Int32 Function(
  IntPtr hProcess,
  IntPtr dwMinimumWorkingSetSize,
  IntPtr dwMaximumWorkingSetSize,
);
typedef _SetProcessWorkingSetSizeDart = int Function(
  int hProcess,
  int dwMinimumWorkingSetSize,
  int dwMaximumWorkingSetSize,
);

/// Trims framework image caches and releases cold working-set pages on Windows.
class MemoryOptimizer {
  MemoryOptimizer._();

  /// Optional UI-layer callback (e.g. clearing Flutter's PaintingBinding imageCache).
  static void Function()? onTrimCaches;

  static bool _winInitialized = false;
  static _GetCurrentProcessDart? _getCurrentProcess;
  static _SetProcessWorkingSetSizeDart? _setWorkingSetSize;
  static DateTime? _lastOsTrim;

  static void _ensureWinApi() {
    if (_winInitialized || !Platform.isWindows) return;
    _winInitialized = true;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      _getCurrentProcess = kernel32.lookupFunction<_GetCurrentProcessNative,
          _GetCurrentProcessDart>('GetCurrentProcess');
      _setWorkingSetSize = kernel32.lookupFunction<
          _SetProcessWorkingSetSizeNative,
          _SetProcessWorkingSetSizeDart>('SetProcessWorkingSetSize');
    } catch (_) {
      _getCurrentProcess = null;
      _setWorkingSetSize = null;
    }
  }

  /// Releases UI caches and trims the Windows process working set when idle.
  static void trim({bool force = false}) {
    try {
      onTrimCaches?.call();
    } catch (_) {}

    if (!Platform.isWindows) return;

    final now = DateTime.now();
    if (!force &&
        _lastOsTrim != null &&
        now.difference(_lastOsTrim!).inMilliseconds < 1000) {
      return;
    }
    _lastOsTrim = now;

    _ensureWinApi();
    final getProc = _getCurrentProcess;
    final setWs = _setWorkingSetSize;
    if (getProc == null || setWs == null) return;

    try {
      final handle = getProc();
      // Passing (SIZE_T)-1 for min and max requests Windows to empty the working set.
      setWs(handle, -1, -1);
    } catch (_) {}
  }
}
