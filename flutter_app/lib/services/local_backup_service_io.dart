import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'auth_service.dart';

const String _kLastBackupDateKey = 'last_auto_local_backup_date';
const String _kLastBackupDirKey = 'last_auto_local_backup_dir';
const int _kRetainDays = 30;

bool get supportsLocalAutoBackup =>
    Platform.isWindows || Platform.isMacOS || Platform.isLinux;

String _todayTag() {
  final now = DateTime.now();
  return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
}

Directory _resolveBackupDirectory() {
  final home = Platform.isWindows
      ? (Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path)
      : (Platform.environment['HOME'] ?? Directory.systemTemp.path);
  final sep = Platform.pathSeparator;
  return Directory('$home${sep}Documents${sep}AP_BELL_ERP_Backups');
}

Future<Map<String, String?>> getLastLocalBackupInfo() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return {
      'date': prefs.getString(_kLastBackupDateKey),
      'dir': prefs.getString(_kLastBackupDirKey) ?? _resolveBackupDirectory().path,
    };
  } catch (_) {
    return {'date': null, 'dir': _resolveBackupDirectory().path};
  }
}

/// Automatically downloads a daily offline Excel (.xlsx) + JSON (.json) backup
/// into Documents/AP_BELL_ERP_Backups on Windows/macOS when an Admin logs in.
/// Keeps the last 30 daily files and cleans up older ones automatically.
/// Returns the saved folder path on success, or null if skipped/failed.
Future<String?> runDailyLocalBackupIfNeeded({bool force = false}) async {
  if (!supportsLocalAutoBackup) return null;
  if (!AuthService.isAdmin) return null;

  try {
    final today = _todayTag();
    final prefs = await SharedPreferences.getInstance();
    final lastDate = prefs.getString(_kLastBackupDateKey);
    final backupDir = _resolveBackupDirectory();
    final sep = Platform.pathSeparator;
    final xlsxFile = File('${backupDir.path}${sep}ERP_Backup_$today.xlsx');
    final jsonFile = File('${backupDir.path}${sep}ERP_Snapshot_$today.json');

    if (!force && lastDate == today && await xlsxFile.exists()) {
      return backupDir.path;
    }

    await backupDir.create(recursive: true);

    final xlsxUrl = ApiService.getAdminBackupUrl();
    final jsonUrl = ApiService.getAdminJsonBackupUrl();
    if (xlsxUrl.endsWith('token=')) return null;

    final client = http.Client();
    try {
      final xlsxResp = await client.get(Uri.parse(xlsxUrl)).timeout(const Duration(seconds: 60));
      if (xlsxResp.statusCode == 200 && xlsxResp.bodyBytes.length > 500) {
        await xlsxFile.writeAsBytes(xlsxResp.bodyBytes, flush: true);
      } else {
        return null;
      }

      final jsonResp = await client.get(Uri.parse(jsonUrl)).timeout(const Duration(seconds: 60));
      if (jsonResp.statusCode == 200 && jsonResp.bodyBytes.length > 50) {
        await jsonFile.writeAsBytes(jsonResp.bodyBytes, flush: true);
      }
    } finally {
      client.close();
    }

    // Rotate old backups beyond 30 days
    final cutoff = DateTime.now().subtract(const Duration(days: _kRetainDays));
    await for (final entity in backupDir.list()) {
      if (entity is File) {
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
          }
        } catch (_) {}
      }
    }

    await prefs.setString(_kLastBackupDateKey, today);
    await prefs.setString(_kLastBackupDirKey, backupDir.path);
    debugPrint('[AutoBackup] Saved daily offline backup to ${backupDir.path}');
    return backupDir.path;
  } catch (e) {
    debugPrint('[AutoBackup] Skipped local backup: $e');
    return null;
  }
}

