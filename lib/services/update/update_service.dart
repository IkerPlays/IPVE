import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../media_tools.dart' show nativeChannel;

const repoOwner = 'IkerPlays';
const repoName = 'IPVE';

enum UpdateChannel { stable, dev }

extension UpdateChannelLabel on UpdateChannel {
  String get label => this == UpdateChannel.stable ? 'Stable' : 'Dev';
}

/// Canal con el que se compiló esta versión (lo fija el CI con --dart-define).
const buildChannel = String.fromEnvironment(
  'IPVE_CHANNEL',
  defaultValue: 'dev',
);

class AppVersion {
  final String version; // 1.2.0
  final int build; // número de ejecución del CI (aumenta siempre)
  final String channel; // stable | dev
  const AppVersion(this.version, this.build, this.channel);

  String get label => channel == 'dev' ? '$version-dev.$build' : version;
}

class ReleaseInfo {
  final String tag;
  final String title;
  final String body;
  final bool prerelease;
  final DateTime publishedAt;
  final String version;
  final int build;
  final String assetName;
  final String assetUrl;
  final int assetSize;

  /// Instalador de Windows (Inno Setup), si existe en la release.
  final String? setupUrl;
  final int? setupSize;

  const ReleaseInfo({
    required this.tag,
    required this.title,
    required this.body,
    required this.prerelease,
    required this.publishedAt,
    required this.version,
    required this.build,
    required this.assetName,
    required this.assetUrl,
    required this.assetSize,
    this.setupUrl,
    this.setupSize,
  });

  UpdateChannel get channel =>
      prerelease ? UpdateChannel.dev : UpdateChannel.stable;
  String get label => prerelease ? '$version-dev.$build' : version;
}

enum InstallOutcome { started, needsPermission, downgradeSaved }

class UpdateService {
  static final _assetRe = RegExp(
    r'^IPVE_(.+)_b(\d+)_(android\.apk|windows-x64\.zip|windows-x64-setup\.exe)$',
  );

  static String get _platformSuffix => Platform.isAndroid
      ? 'android.apk'
      : Platform.isWindows
      ? 'windows-x64.zip'
      : '';

  static Future<AppVersion> currentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersion(
      info.version,
      int.tryParse(info.buildNumber) ?? 0,
      buildChannel,
    );
  }

  // ---- Preferencias --------------------------------------------------------

  static Future<UpdateChannel> savedChannel() async {
    final sp = await SharedPreferences.getInstance();
    final v = sp.getString('update_channel');
    if (v == null) {
      return buildChannel == 'stable'
          ? UpdateChannel.stable
          : UpdateChannel.dev;
    }
    return UpdateChannel.values.firstWhere(
      (c) => c.name == v,
      orElse: () => UpdateChannel.stable,
    );
  }

  static Future<void> saveChannel(UpdateChannel c) async =>
      (await SharedPreferences.getInstance()).setString(
        'update_channel',
        c.name,
      );

  static Future<bool> autoCheck() async =>
      (await SharedPreferences.getInstance()).getBool('auto_check') ?? true;

  static Future<void> setAutoCheck(bool v) async =>
      (await SharedPreferences.getInstance()).setBool('auto_check', v);

  // ---- GitHub ----------------------------------------------------------------

  /// Todas las releases publicadas con binario para esta plataforma,
  /// ordenadas de la más nueva a la más antigua.
  static Future<List<ReleaseInfo>> fetchReleases() async {
    final uri = Uri.https(
      'api.github.com',
      '/repos/$repoOwner/$repoName/releases',
      {'per_page': '100'},
    );
    final res = await http
        .get(
          uri,
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'IPVE-updater',
            'X-GitHub-Api-Version': '2022-11-28',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('GitHub respondió ${res.statusCode}');
    }
    final list = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
    final out = <ReleaseInfo>[];
    for (final r in list) {
      if (r['draft'] == true) continue;
      final assets = (r['assets'] as List? ?? []).cast<Map<String, dynamic>>();
      Map<String, dynamic>? main;
      Map<String, dynamic>? setup;
      String? ver;
      int? build;
      for (final a in assets) {
        final m = _assetRe.firstMatch(a['name'] as String? ?? '');
        if (m == null) continue;
        if (m.group(3) == _platformSuffix) {
          main = a;
          ver = m.group(1);
          build = int.parse(m.group(2)!);
        } else if (Platform.isWindows &&
            m.group(3) == 'windows-x64-setup.exe') {
          setup = a;
        }
      }
      if (main == null || ver == null || build == null) continue;
      out.add(
        ReleaseInfo(
          tag: r['tag_name'] as String,
          title: (r['name'] as String?) ?? r['tag_name'] as String,
          body: (r['body'] as String?) ?? '',
          prerelease: r['prerelease'] == true,
          publishedAt:
              DateTime.tryParse(r['published_at'] ?? '') ?? DateTime.now(),
          version: ver,
          build: build,
          assetName: main['name'] as String,
          assetUrl: main['browser_download_url'] as String,
          assetSize: (main['size'] as num?)?.toInt() ?? 0,
          setupUrl: setup?['browser_download_url'] as String?,
          setupSize: (setup?['size'] as num?)?.toInt(),
        ),
      );
    }
    out.sort((a, b) => b.build.compareTo(a.build));
    return out;
  }

  /// Última release del [channel] más nueva que [current], o null.
  /// En el canal dev se incluyen también las stable (una stable es siempre
  /// una opción válida para quien sigue dev).
  static ReleaseInfo? newest(
    List<ReleaseInfo> all,
    UpdateChannel channel,
    AppVersion current,
  ) {
    final candidates = all.where(
      (r) => channel == UpdateChannel.dev || r.channel == UpdateChannel.stable,
    );
    final best = candidates.isEmpty ? null : candidates.first;
    if (best != null && best.build > current.build) return best;
    return null;
  }

  // ---- Descarga e instalación -----------------------------------------------

  static Future<File> download(
    String url,
    String fileName,
    void Function(double progress) onProgress, {
    int? expectedSize,
  }) async {
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'ipve_update', fileName));
    await file.parent.create(recursive: true);
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = 'IPVE-updater';
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw Exception('Descarga fallida (${resp.statusCode})');
      }
      final total = resp.contentLength ?? expectedSize ?? 0;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress(received / total);
      }
      await sink.flush();
      await sink.close();
      if (total > 0 && received < total) {
        throw Exception('Descarga incompleta');
      }
      return file;
    } finally {
      client.close();
    }
  }

  /// Descarga e instala [release]. En Windows cierra la app y la reabre.
  static Future<InstallOutcome> install(
    ReleaseInfo release,
    AppVersion current,
    void Function(double progress) onProgress, {
    void Function(String stage)? onStage,
  }) async {
    if (Platform.isAndroid) {
      // Android 13+: permiso para avisar de que la app se actualizó (la app
      // no puede reabrirse sola tras instalar; se muestra una notificación).
      try {
        await nativeChannel.invokeMethod('requestNotifications');
      } catch (_) {}
      final file = await download(
        release.assetUrl,
        release.assetName,
        onProgress,
        expectedSize: release.assetSize,
      );
      final isDowngrade = release.build < current.build;
      if (isDowngrade) {
        // Android no permite instalar un versionCode menor sin desinstalar.
        await nativeChannel.invokeMethod('saveToDownloads', {
          'path': file.path,
          'name': release.assetName,
        });
        return InstallOutcome.downgradeSaved;
      }
      final ok = await nativeChannel.invokeMethod<bool>('canInstall') ?? false;
      if (!ok) {
        await nativeChannel.invokeMethod('openInstallSettings');
        return InstallOutcome.needsPermission;
      }
      await nativeChannel.invokeMethod('installApk', {'path': file.path});
      return InstallOutcome.started;
    }
    if (Platform.isWindows) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final installed = File(p.join(exeDir, 'unins000.exe')).existsSync();
      if (installed && release.setupUrl != null) {
        final setup = await download(
          release.setupUrl!,
          p.basename(Uri.parse(release.setupUrl!).path),
          onProgress,
          expectedSize: release.setupSize,
        );
        onStage?.call('Instalando… IPVE se reabrirá sola');
        await Process.start(setup.path, const [
          '/VERYSILENT',
          '/SP-',
          '/NOCANCEL',
          '/SUPPRESSMSGBOXES',
          '/NORESTART',
          '/CLOSEAPPLICATIONS',
          '/RESTARTAPPLICATIONS',
        ], mode: ProcessStartMode.detached);
        exit(0);
      }
      // Versión portable: se reemplazan los archivos con un script externo.
      final zip = await download(
        release.assetUrl,
        release.assetName,
        onProgress,
        expectedSize: release.assetSize,
      );
      final script = File(p.join(zip.parent.path, 'ipve_update.ps1'));
      await script.writeAsString(_portableScript);
      onStage?.call('Aplicando actualización… IPVE se reabrirá sola');
      await Process.start('powershell.exe', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-ProcId',
        '$pid',
        '-Zip',
        zip.path,
        '-Dir',
        exeDir,
        '-Exe',
        Platform.resolvedExecutable,
      ], mode: ProcessStartMode.detached);
      exit(0);
    }
    throw UnsupportedError('Plataforma no soportada');
  }

  static Future<void> openAndroidUninstall() async {
    await nativeChannel.invokeMethod('uninstallSelf');
  }

  @visibleForTesting
  static const portableScript = _portableScript;
}

const _portableScript = r'''
param([int]$ProcId, [string]$Zip, [string]$Dir, [string]$Exe)
$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $ProcId -Timeout 60 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 500
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ipve_extract_' + [guid]::NewGuid().ToString('N'))
Expand-Archive -Path $Zip -DestinationPath $tmp -Force
$src = $tmp
$inner = Get-ChildItem $tmp | Where-Object { $_.PSIsContainer }
if ((Get-ChildItem $tmp -File).Count -eq 0 -and $inner.Count -eq 1) { $src = $inner[0].FullName }
Copy-Item -Path (Join-Path $src '*') -Destination $Dir -Recurse -Force
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $Zip -Force -ErrorAction SilentlyContinue
Start-Process -FilePath $Exe
''';
