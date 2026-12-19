import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Downloads [zipUrl] (TransportERP-macOS.zip), extracts it via macOS `ditto`,
/// swaps the running `.app` bundle in-place, and relaunches automatically.
/// Returns `null` on success (process exits to relaunch), or an error string.
Future<String?> runMacOsInAppUpdate({
  required String zipUrl,
  required int currentBuildNumber,
  required int expectedBuildNumber,
  required void Function(double progress, String status) onProgress,
}) async {
  if (!Platform.isMacOS) {
    return 'Not running on macOS.';
  }

  // Locate the enclosing `.app` bundle from Platform.resolvedExecutable
  // e.g. /Applications/Transport ERP.app/Contents/MacOS/transport_erp_app
  final exe = Platform.resolvedExecutable;
  final appIdx = exe.indexOf('.app/');
  if (appIdx == -1) {
    return 'Could not detect installed .app bundle path.';
  }
  final currentAppPath = exe.substring(0, appIdx + 4);

  if (currentAppPath.startsWith('/Volumes/')) {
    return 'Please drag Transport ERP.app into your Applications folder first, then click Update & Relaunch.';
  }

  final tmpDir = Directory('/tmp/transport_erp_update_${DateTime.now().millisecondsSinceEpoch}');
  final zipFile = File('${tmpDir.path}/update.zip');
  final stageDir = Directory('${tmpDir.path}/stage');

  try {
    await tmpDir.create(recursive: true);
    await stageDir.create(recursive: true);

    onProgress(0.05, 'Connecting to GitHub Releases...');
    final cacheBustUri = Uri.parse(zipUrl).replace(queryParameters: {
      ...Uri.parse(zipUrl).queryParameters,
      'b': '$expectedBuildNumber',
      't': '${DateTime.now().millisecondsSinceEpoch}',
    });

    bool downloadedViaDart = false;
    final client = http.Client();
    try {
      final request = http.Request('GET', cacheBustUri);
      request.headers['Cache-Control'] = 'no-cache';
      final streamed = await client.send(request).timeout(const Duration(seconds: 30));
      if (streamed.statusCode != 200) {
        return 'Download failed (HTTP ${streamed.statusCode}). Please retry in a minute.';
      }

      final totalBytes = streamed.contentLength ?? 0;
      int received = 0;
      final sink = zipFile.openWrite();
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final pct = (received / totalBytes).clamp(0.0, 1.0);
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          final mbTotal = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          onProgress(0.05 + pct * 0.75, 'Downloading $mbDone / $mbTotal MB...');
        } else {
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress(0.45, 'Downloading $mbDone MB...');
        }
      }
      await sink.flush();
      await sink.close();
      downloadedViaDart = true;
    } catch (_) {
      // Fallback to OS native TLS (macOS /usr/bin/curl or Windows Schannel curl.exe / PowerShell)
      downloadedViaDart = false;
    } finally {
      client.close();
    }

    if (!downloadedViaDart) {
      onProgress(0.25, 'Downloading via macOS secure transfer...');
      final curlRes = await Process.run(
        '/usr/bin/curl',
        ['-fL', '-o', zipFile.path, cacheBustUri.toString()],
      ).timeout(const Duration(minutes: 3));
      if (curlRes.exitCode != 0 || !await zipFile.exists() || await zipFile.length() < 100000) {
        return 'macOS download failed: ${curlRes.stderr}';
      }
      onProgress(0.80, 'Download complete.');
    }

    onProgress(0.85, 'Extracting update...');
    final unzipRes = await Process.run(
      '/usr/bin/ditto',
      ['-x', '-k', zipFile.path, stageDir.path],
    );
    if (unzipRes.exitCode != 0) {
      return 'Failed to extract update archive: ${unzipRes.stderr}';
    }

    // Find extracted .app bundle inside stageDir
    Directory? extractedApp;
    for (final entity in stageDir.listSync()) {
      if (entity is Directory && entity.path.endsWith('.app')) {
        extractedApp = entity;
        break;
      }
    }
    if (extractedApp == null) {
      return 'Update archive did not contain a valid .app bundle.';
    }

    // Verify downloaded build number from Info.plist before replacing current app
    onProgress(0.90, 'Verifying downloaded build...');
    final plistPath = '${extractedApp.path}/Contents/Info.plist';
    final plistRes = await Process.run(
      '/usr/libexec/PlistBuddy',
      ['-c', 'Print :CFBundleVersion', plistPath],
    );
    if (plistRes.exitCode == 0) {
      final downloadedBuild = int.tryParse(plistRes.stdout.toString().trim());
      if (downloadedBuild != null && downloadedBuild <= currentBuildNumber) {
        try {
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        } catch (_) {}
        return 'New build (b$expectedBuildNumber) is still finishing on GitHub (downloaded b$downloadedBuild). Please retry in 2 minutes.';
      }
    }

    onProgress(0.95, 'Installing & relaunching...');

    // Write a tiny detached shell script to swap the bundle after this process exits
    final scriptFile = File('${tmpDir.path}/apply_update.sh');
    String sq(String s) => "'${s.replaceAll("'", "'\\''")}'";
    final script = '''#!/bin/sh
sleep 1
rm -rf ${sq(currentAppPath)}
mv ${sq(extractedApp.path)} ${sq(currentAppPath)}
open -n ${sq(currentAppPath)}
rm -rf ${sq(tmpDir.path)}
''';
    await scriptFile.writeAsString(script);
    await Process.run('/bin/chmod', ['+x', scriptFile.path]);

    await Process.start(
      '/bin/sh',
      [scriptFile.path],
      mode: ProcessStartMode.detached,
    );

    // Exit current instance so the detached script replaces & relaunches cleanly
    exit(0);
  } catch (e) {
    try {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    } catch (_) {}
    return 'Update failed: $e';
  }
}

/// Downloads [zipUrl] (TransportERP-Windows-Release.zip), extracts it via PowerShell,
/// swaps all files in the running app directory via robocopy after exit, and relaunches.
/// Returns `null` on success (process exits to relaunch), or an error string.
Future<String?> runWindowsInAppUpdate({
  required String zipUrl,
  required int currentBuildNumber,
  required int expectedBuildNumber,
  required void Function(double progress, String status) onProgress,
}) async {
  if (!Platform.isWindows) {
    return 'Not running on Windows.';
  }

  final exePath = Platform.resolvedExecutable;
  final appDir = File(exePath).parent.path;
  final tempRoot = Platform.environment['TEMP'] ?? Directory.systemTemp.path;
  final tmpDir = Directory('$tempRoot\\transport_erp_update_${DateTime.now().millisecondsSinceEpoch}');
  final isInstallerExe = zipUrl.toLowerCase().split('?').first.endsWith('.exe');
  final zipFile = File('${tmpDir.path}\\${isInstallerExe ? 'TransportERP-Windows-Setup.exe' : 'update.zip'}');
  final stageDir = Directory('${tmpDir.path}\\stage');

  try {
    await tmpDir.create(recursive: true);
    await stageDir.create(recursive: true);

    onProgress(0.05, 'Connecting to GitHub Releases...');
    final cacheBustUri = Uri.parse(zipUrl).replace(queryParameters: {
      ...Uri.parse(zipUrl).queryParameters,
      'b': '$expectedBuildNumber',
      't': '${DateTime.now().millisecondsSinceEpoch}',
    });

    bool downloadedViaDart = false;
    final client = http.Client();
    try {
      final request = http.Request('GET', cacheBustUri);
      request.headers['Cache-Control'] = 'no-cache';
      final streamed = await client.send(request).timeout(const Duration(seconds: 30));
      if (streamed.statusCode != 200) {
        return 'Download failed (HTTP ${streamed.statusCode}). Please retry in a minute.';
      }

      final totalBytes = streamed.contentLength ?? 0;
      int received = 0;
      final sink = zipFile.openWrite();
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final pct = (received / totalBytes).clamp(0.0, 1.0);
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          final mbTotal = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          onProgress(0.05 + pct * 0.75, 'Downloading $mbDone / $mbTotal MB...');
        } else {
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress(0.45, 'Downloading $mbDone MB...');
        }
      }
      await sink.flush();
      await sink.close();
      downloadedViaDart = true;
    } catch (_) {
      // Fallback to OS native TLS (macOS /usr/bin/curl or Windows Schannel curl.exe / PowerShell)
      downloadedViaDart = false;
    } finally {
      client.close();
    }

    if (!downloadedViaDart) {
      onProgress(0.25, 'Downloading via Windows secure transfer...');
      String psQuoteUrl(String s) => "'${s.replaceAll("'", "''")}'";
      final curlRes = await Process.run(
        'curl.exe',
        ['-fL', '--ssl-no-revoke', '-o', zipFile.path, cacheBustUri.toString()],
      ).timeout(const Duration(minutes: 3));

      if (curlRes.exitCode != 0 || !await zipFile.exists() || await zipFile.length() < 100000) {
        // Secondary fallback: PowerShell Invoke-WebRequest using Windows native TLS 1.2+
        onProgress(0.45, 'Retrying download via PowerShell...');
        final psRes = await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            '[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; '
                'Invoke-WebRequest -Uri ${psQuoteUrl(cacheBustUri.toString())} -OutFile ${psQuoteUrl(zipFile.path)} -UseBasicParsing',
          ],
        ).timeout(const Duration(minutes: 3));
        if (psRes.exitCode != 0 || !await zipFile.exists() || await zipFile.length() < 100000) {
          return 'Windows download failed: ${psRes.stderr.toString().trim().isNotEmpty ? psRes.stderr : curlRes.stderr}';
        }
      }
      onProgress(0.80, 'Download complete.');
    }

    if (isInstallerExe) {
      if (!await zipFile.exists() || await zipFile.length() < 5000000) {
        return 'Downloaded installer is incomplete. Please retry.';
      }
      onProgress(0.96, 'Running silent installer & relaunching...');
      final exeName = exePath.split('\\').last;
      final setupLog = '$tempRoot\\transport_erp_setup.log';
      final batFile = File('${tmpDir.path}\\run_setup.bat');
      final bat = '''@echo off
timeout /t 1 /nobreak >nul
taskkill /F /IM "$exeName" >nul 2>&1
for /L %%i in (1,1,20) do (
  tasklist /FI "IMAGENAME eq $exeName" 2>nul | find /I "$exeName" >nul
  if errorlevel 1 goto :runsetup
  timeout /t 1 /nobreak >nul
)
:runsetup
"${zipFile.path}" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /FORCECLOSEAPPLICATIONS /LOG="$setupLog"
timeout /t 2 /nobreak >nul
rmdir /S /Q "${tmpDir.path}" >nul 2>&1
''';
      await batFile.writeAsString(bat.replaceAll('\n', '\r\n'));
      await Process.start(
        'cmd.exe',
        ['/c', 'start', '', '/min', 'cmd.exe', '/c', batFile.path],
        mode: ProcessStartMode.detached,
        runInShell: false,
      );
      exit(0);
    }

    onProgress(0.85, 'Extracting update...');
    String psQuote(String s) => "'${s.replaceAll("'", "''")}'";
    final unzipRes = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Expand-Archive -Path ${psQuote(zipFile.path)} -DestinationPath ${psQuote(stageDir.path)} -Force',
      ],
    );
    if (unzipRes.exitCode != 0) {
      return 'Failed to extract update archive: ${unzipRes.stderr}';
    }

    // Verify extracted .exe exists
    final exeName = exePath.split('\\').last;
    final extractedExe = File('${stageDir.path}\\$exeName');
    if (!await extractedExe.exists()) {
      return 'Update archive did not contain $exeName.';
    }

    // Verify extracted .exe build number when available in FileVersionInfo
    onProgress(0.91, 'Verifying downloaded build...');
    final verRes = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        '(Get-Item ${psQuote(extractedExe.path)}).VersionInfo.FilePrivatePart',
      ],
    );
    if (verRes.exitCode == 0) {
      final downloadedBuild = int.tryParse(verRes.stdout.toString().trim());
      if (downloadedBuild != null && downloadedBuild > 0 && downloadedBuild <= currentBuildNumber) {
        try {
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        } catch (_) {}
        return 'New build (b$expectedBuildNumber) is still finishing on GitHub (downloaded b$downloadedBuild). Please retry in 2 minutes.';
      }
    }

    onProgress(0.96, 'Installing & relaunching...');

    // Check if install directory is writable (e.g. %LOCALAPPDATA% vs Program Files)
    bool isAppDirWritable = false;
    try {
      final probe = File('$appDir\\.erp_write_test_${DateTime.now().millisecondsSinceEpoch}');
      await probe.writeAsString('ok');
      await probe.delete();
      isAppDirWritable = true;
    } catch (_) {
      isAppDirWritable = false;
    }

    final logFile = '$tempRoot\\transport_erp_update.log';
    final batFile = File('${tmpDir.path}\\apply_update.bat');
    final bat = '''@echo off
setlocal enabledelayedexpansion
echo [%date% %time%] Starting update to b$expectedBuildNumber > "$logFile"
timeout /t 1 /nobreak >nul
taskkill /F /IM "$exeName" >nul 2>&1
for /L %%i in (1,1,20) do (
  tasklist /FI "IMAGENAME eq $exeName" 2>nul | find /I "$exeName" >nul
  if errorlevel 1 goto :ready
  timeout /t 1 /nobreak >nul
)
:ready
echo [%date% %time%] Copying files to "$appDir" >> "$logFile"
robocopy "${stageDir.path}" "$appDir" /E /IS /IT /R:15 /W:1 >> "$logFile" 2>&1
if errorlevel 8 (
  echo [%date% %time%] robocopy failed with errorlevel !errorlevel! >> "$logFile"
) else (
  echo [%date% %time%] robocopy succeeded >> "$logFile"
)
echo [%date% %time%] Relaunching "$exePath" >> "$logFile"
start "" /D "$appDir" "$exePath"
timeout /t 2 /nobreak >nul
rmdir /S /Q "${tmpDir.path}" >nul 2>&1
''';
    await batFile.writeAsString(bat.replaceAll('\n', '\r\n'));

    if (isAppDirWritable) {
      await Process.start(
        'cmd.exe',
        ['/c', 'start', '', '/min', 'cmd.exe', '/c', batFile.path],
        mode: ProcessStartMode.detached,
        runInShell: false,
      );
    } else {
      // Program Files / protected folder: request UAC elevation once so robocopy succeeds
      String psBatQuote(String s) => "'${s.replaceAll("'", "''")}'";
      await Process.start(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          'Start-Process cmd.exe -ArgumentList ${psBatQuote('/c "${batFile.path}"')} -Verb RunAs -WindowStyle Hidden',
        ],
        mode: ProcessStartMode.detached,
        runInShell: false,
      );
    }

    exit(0);
  } catch (e) {
    try {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    } catch (_) {}
    return 'Update failed: $e';
  }
}

/// Downloads [apkUrl] directly into Android's app cache directory with live
/// progress and launches Android's native Package Installer sheet via FileProvider.
Future<String?> runAndroidInAppUpdate({
  required String apkUrl,
  required void Function(double progress, String status) onProgress,
}) async {
  if (!Platform.isAndroid) {
    return 'Not running on Android.';
  }
  try {
    onProgress(0.03, 'Connecting to update server...');
    const channel = MethodChannel('com.transporterp/updater');
    String cachePath = Directory.systemTemp.path;
    try {
      final nativeCache = await channel.invokeMethod<String>('getCacheDir');
      if (nativeCache != null && nativeCache.isNotEmpty) {
        cachePath = nativeCache;
      }
    } catch (_) {}

    final apkFile = File('$cachePath/ap_bell_erp_update.apk');
    if (await apkFile.exists()) {
      await apkFile.delete();
    }

    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(apkUrl));
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        return 'Download failed (HTTP ${resp.statusCode}).';
      }
      final totalBytes = resp.contentLength ?? 0;
      int received = 0;
      final sink = apkFile.openWrite();
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final pct = (received / totalBytes).clamp(0.0, 1.0);
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          final mbTot = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          onProgress(
            0.05 + pct * 0.88,
            'Downloading update... ${(pct * 100).toStringAsFixed(0)}% ($mbDone / $mbTot MB)',
          );
        } else {
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress(0.50, 'Downloading update... $mbDone MB');
        }
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }

    if (!await apkFile.exists() || await apkFile.length() < 1000000) {
      return 'Downloaded APK was incomplete. Please try again.';
    }

    onProgress(0.96, 'Opening Android installer...');
    final installStatus = await channel.invokeMethod<dynamic>('installApk', {'path': apkFile.path});
    if (installStatus == 'NEEDS_PERMISSION') {
      return 'Please turn ON "Allow from this source" for AP.BELL ERP in the Settings screen that just opened, then tap Update again.';
    }
    onProgress(1.0, 'Tap "Update" on the Android prompt to finish.');
    return null;
  } catch (e) {
    return 'Android update error: $e';
  }
}

