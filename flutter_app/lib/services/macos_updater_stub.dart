/// Web stub for desktop in-app self-updater (unused on Web).
Future<String?> runMacOsInAppUpdate({
  required String zipUrl,
  required int currentBuildNumber,
  required int expectedBuildNumber,
  required void Function(double progress, String status) onProgress,
}) async {
  return 'In-app macOS self-update is only available on macOS desktop.';
}

Future<String?> runWindowsInAppUpdate({
  required String zipUrl,
  required int currentBuildNumber,
  required int expectedBuildNumber,
  required void Function(double progress, String status) onProgress,
}) async {
  return 'In-app Windows self-update is only available on Windows desktop.';
}

Future<String?> runAndroidInAppUpdate({
  required String apkUrl,
  required void Function(double progress, String status) onProgress,
}) async {
  return 'In-app Android APK update is only available on Android.';
}

