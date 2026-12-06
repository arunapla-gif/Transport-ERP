import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'api_service.dart';
import 'auth_service.dart';
import 'update_service.dart';

/// Fire-and-forget remote client error logger.
/// Sends uncaught Windows / macOS / Web app errors to Railway (/api/system/client-error)
/// so admins & developers can inspect client-side crashes without screenshots.
class ErrorReporter {
  static final Map<String, DateTime> _recentFingerprints = {};
  static const Duration _dedupeWindow = Duration(seconds: 30);

  static String get _platformLabel {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
        return 'windows';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.linux:
        return 'linux';
      default:
        return 'unknown';
    }
  }

  static void report(
    Object error,
    StackTrace? stack, {
    String source = 'uncaught',
    String? contextInfo,
  }) {
    final msg = error.toString().trim();
    if (msg.isEmpty) return;

    // Rate-limit identical error bursts
    final fingerprint = '$source|${msg.length > 140 ? msg.substring(0, 140) : msg}';
    final now = DateTime.now();
    final last = _recentFingerprints[fingerprint];
    if (last != null && now.difference(last) < _dedupeWindow) {
      return;
    }
    _recentFingerprints[fingerprint] = now;
    if (_recentFingerprints.length > 50) {
      _recentFingerprints.clear();
    }

    final stackText = stack?.toString() ?? '';
    final payload = {
      'platform': _platformLabel,
      'appVersion': UpdateService.appVersion,
      'buildNumber': UpdateService.appBuildNumber,
      'user': AuthService.userName.isNotEmpty ? AuthService.userName : 'anonymous',
      'role': AuthService.role,
      'branch': ApiService.activeBranch,
      'source': source,
      'context': contextInfo ?? '',
      'message': msg.length > 1500 ? msg.substring(0, 1500) : msg,
      'stack': stackText.length > 4000 ? stackText.substring(0, 4000) : stackText,
    };

    // Never block UI or throw secondary errors
    Future<void>(() async {
      try {
        final uri = Uri.parse('${ApiService.baseUrl}/system/client-error');
        final headers = <String, String>{
          'Content-Type': 'application/json',
          if (AuthService.token != null && AuthService.token!.isNotEmpty)
            'Authorization': 'Bearer ${AuthService.token}',
        };
        await http
            .post(uri, headers: headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 6));
      } catch (_) {}
    });
  }
}
