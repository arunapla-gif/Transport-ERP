Future<String?> runDailyLocalBackupIfNeeded({bool force = false}) async => null;

Future<Map<String, String?>> getLastLocalBackupInfo() async => {
      'date': null,
      'dir': null,
    };

bool get supportsLocalAutoBackup => false;

