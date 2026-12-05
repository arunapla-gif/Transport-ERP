/// Web stub for macOS in-app self-updater (unused on Web).
Future<String?> runMacOsInAppUpdate({
  required String zipUrl,
  required void Function(double progress, String status) onProgress,
}) async {
  return 'In-app macOS self-update is only available on macOS desktop.';
}

