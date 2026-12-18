import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'app_config.dart';

class ClipboardImageService {
  static const _script = r'''
import os, sys, time
import gi
gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, Gdk

out_dir = sys.argv[1]
cb = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)

if cb.wait_is_image_available():
    pixbuf = cb.wait_for_image()
    if pixbuf is not None:
        os.makedirs(out_dir, exist_ok=True)
        ts = time.strftime('%Y%m%d-%H%M%S')
        ms = int((time.time() % 1) * 1000)
        out_path = os.path.join(out_dir, f'clipboard-{ts}-{ms:03d}.png')
        pixbuf.savev(out_path, 'png', [], [])
        print(out_path)
        sys.exit(0)

if cb.wait_is_uris_available():
    uris = cb.wait_for_uris() or []
    img_exts = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'}
    for uri in uris:
        if uri.startswith('file://'):
            path = uri[7:]
            if os.path.isfile(path) and os.path.splitext(path)[1].lower() in img_exts:
                print(path)
                sys.exit(0)
''';

  static Future<String?> saveClipboardImage() async {
    try {
      final textData = await Clipboard.getData(Clipboard.kTextPlain);
      if (textData?.text != null && textData!.text!.isNotEmpty) {
        return null;
      }

      final outDir = p.join(AppConfig.stateDir, 'clipboard');
      if (Platform.isLinux) {
        final res = await Process.run('python3', ['-c', _script, outDir]);
        if (res.exitCode != 0) return null;
        final outPath = (res.stdout as String).trim();
        if (outPath.isNotEmpty && await File(outPath).exists()) return outPath;
        return null;
      }

      if (Platform.isMacOS) {
        await Directory(outDir).create(recursive: true);
        final ts = DateTime.now().millisecondsSinceEpoch;
        final outPath = p.join(outDir, 'clipboard-$ts.png');
        final res = await Process.run('osascript', [
          '-e',
          'try\nset imgData to the clipboard as «class PNGf»\nset f to open for access POSIX file "$outPath" with write permission\nwrite imgData to f\nclose access f\nreturn "$outPath"\non error\nreturn ""\nend try',
        ]);
        if (res.exitCode == 0 && (res.stdout as String).trim().isNotEmpty) {
          if (await File(outPath).exists()) return outPath;
        }
        return null;
      }

      if (Platform.isWindows) {
        await Directory(outDir).create(recursive: true);
        final ts = DateTime.now().millisecondsSinceEpoch;
        final outPath = p.join(outDir, 'clipboard-$ts.png');
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          '\$img = Get-Clipboard -Format Image; if (\$img -ne \$null) { \$img.Save("$outPath", [System.Drawing.Imaging.ImageFormat]::Png); Write-Output "$outPath" }',
        ]);
        if (res.exitCode == 0 && (res.stdout as String).trim().isNotEmpty) {
          if (await File(outPath).exists()) return outPath;
        }
        return null;
      }

      return null;
    } catch (_) {
      return null;
    }
  }
}
