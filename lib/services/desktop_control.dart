import 'dart:io';

/// Screen capture and `xdotool` desktop-control helpers for Linux.
class DesktopControl {
  /// Captures the current screen to `~/.local/state/andy/clipboard/screen-<ts>.png`.
  /// Returns the file path on success, or `null` if no capture tool succeeded.
  static Future<String?> captureScreen() async {
    final home = Platform.environment['HOME'] ?? '/tmp';
    final dir = Directory('$home/.local/state/andy/clipboard');
    await dir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final outPath = '${dir.path}/screen-$ts.png';

    if (File('/usr/bin/gnome-screenshot').existsSync()) {
      final res = await Process.run('/usr/bin/gnome-screenshot', ['-f', outPath]);
      if (res.exitCode == 0 && File(outPath).existsSync()) return outPath;
    }
    if (File('/usr/bin/import').existsSync()) {
      final res = await Process.run('/usr/bin/import', ['-window', 'root', outPath]);
      if (res.exitCode == 0 && File(outPath).existsSync()) return outPath;
    }
    if (File('/usr/bin/grim').existsSync()) {
      final res = await Process.run('/usr/bin/grim', [outPath]);
      if (res.exitCode == 0 && File(outPath).existsSync()) return outPath;
    }
    return null;
  }

  static Future<bool> clickAt(int x, int y) async {
    if (!File('/usr/bin/xdotool').existsSync()) return false;
    final res = await Process.run('/usr/bin/xdotool', [
      'mousemove',
      '$x',
      '$y',
      'click',
      '1',
    ]);
    return res.exitCode == 0;
  }

  static Future<bool> typeText(String text) async {
    if (!File('/usr/bin/xdotool').existsSync() || text.isEmpty) return false;
    final res = await Process.run('/usr/bin/xdotool', [
      'type',
      '--clearmodifiers',
      '--delay',
      '12',
      text,
    ]);
    return res.exitCode == 0;
  }

  static Future<bool> pressKey(String combo) async {
    if (!File('/usr/bin/xdotool').existsSync() || combo.isEmpty) return false;
    final res = await Process.run('/usr/bin/xdotool', ['key', combo]);
    return res.exitCode == 0;
  }
}
