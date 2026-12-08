import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Set by CI (`--dart-define`); empty in dev builds, which never update.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const _feed = String.fromEnvironment('UPDATE_URL');

/// The installer CI publishes for this platform (see ci/package.py).
final String? updateAsset = switch (Abi.current()) {
  Abi.macosArm64 => 'TraceOverlay-macos-arm64.dmg',
  Abi.windowsX64 => 'TraceOverlay-windows-x64-setup.exe',
  Abi.linuxX64 => 'TraceOverlay-linux-x86_64.AppImage',
  Abi.linuxArm64 => 'TraceOverlay-linux-aarch64.AppImage',
  _ => null,
};

/// True when dotted version [a] is newer than [b]; `v` prefixes are ignored.
bool isNewer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.replaceFirst('v', '').split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

/// The released version when it is newer than this build, else null.
/// Offline or a broken feed is not an error the user can act on.
Future<String?> checkForUpdate() async {
  if (_feed.isEmpty || updateAsset == null || appVersion == 'dev') return null;
  // Only the AppImage can replace itself; a hand-copied bundle updates by hand.
  if (Platform.isLinux && Platform.environment['APPIMAGE'] == null) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final res = await (await client.getUrl(Uri.parse('$_feed/latest/download/version.txt'))).close();
    if (res.statusCode != 200) return null;
    final latest = (await res.transform(utf8.decoder).join()).trim();
    return isNewer(latest, appVersion) ? latest : null;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// The SHA-256 that [sums] (`sha256sum` output, as the release job writes
/// SHA256SUMS) lists for [asset], or null when it lists none.
String? expectedSha256(String sums, String asset) {
  for (final line in const LineSplitter().convert(sums)) {
    final m = RegExp(r'^([0-9a-fA-F]{64}) [ *](.+)$').firstMatch(line.trim());
    if (m != null && m[2] == asset) return m[1]!.toLowerCase();
  }
  return null;
}

/// Downloads [version]'s installer, installs it and restarts into it.
///
/// Windows runs the Inno Setup installer, which relaunches the app itself.
/// macOS swaps the .app in place from the DMG; Linux swaps the AppImage.
/// Files fetched with HttpClient carry no quarantine flag, so Gatekeeper does
/// not stop the unsigned build on relaunch.
Future<void> installUpdate(String version, void Function(double) onProgress) async {
  final exe = File(Platform.resolvedExecutable);
  // Download beside the target on Linux: a rename across filesystems fails.
  final appImage = Platform.environment['APPIMAGE'];
  final dir = appImage != null
      ? File(appImage).parent
      : await Directory.systemTemp.createTemp('traceoverlay-update');
  final file = File('${dir.path}/$updateAsset.part');

  final client = HttpClient();
  try {
    // Fail closed: a release without a checksum for this asset installs nothing.
    final sumsRes = await (await client.getUrl(Uri.parse('$_feed/download/v$version/SHA256SUMS'))).close();
    if (sumsRes.statusCode != 200) throw HttpException('SHA256SUMS: HTTP ${sumsRes.statusCode}');
    final want = expectedSha256(await sumsRes.transform(utf8.decoder).join(), updateAsset!);
    if (want == null) throw StateError('SHA256SUMS lists no $updateAsset');
    final res = await (await client.getUrl(Uri.parse('$_feed/download/v$version/$updateAsset'))).close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final sink = file.openWrite();
    var got = 0;
    await for (final chunk in res) {
      sink.add(chunk);
      got += chunk.length;
      if (res.contentLength > 0) onProgress(got / res.contentLength);
    }
    await sink.close();
    final got256 = (await sha256.bind(file.openRead()).first).toString();
    if (got256 != want) {
      await file.delete();
      throw StateError('$updateAsset: checksum mismatch, update not installed');
    }
  } finally {
    client.close();
  }

  if (Platform.isWindows) {
    final setup = await file.rename(file.path.replaceFirst('.part', ''));
    await Process.start(setup.path, ['/SILENT', '/SP-'], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    final app = exe.parent.parent.parent; // …/TraceOverlay.app/Contents/MacOS/x
    final mnt = '${file.parent.path}/mnt';
    await _run('hdiutil', ['attach', '-nobrowse', '-readonly', '-mountpoint', mnt, file.path]);
    try {
      final staged = '${app.path}.new';
      await _run('ditto', ['$mnt/TraceOverlay.app', staged]);
      final old = await app.rename('${app.path}.old');
      await Directory(staged).rename(app.path);
      await old.delete(recursive: true);
    } finally {
      await _run('hdiutil', ['detach', mnt]);
    }
    await Process.start('open', ['-n', app.path], mode: ProcessStartMode.detached);
  } else {
    await _run('chmod', ['+x', file.path]);
    await file.rename(appImage!);
    await Process.start(appImage, [], mode: ProcessStartMode.detached);
  }
  exit(0);
}

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) throw ProcessException(exe, args, '${r.stderr}', r.exitCode);
}
