import 'dart:io';

/// On Windows laptops with antivirus HTTPS scanning (Quick Heal, Avast, Kaspersky,
/// McAfee, etc.) or outdated root CAs, Chrome/Edge trust the Windows Certificate Store
/// while Dart's embedded BoringSSL rejects the intercepted cert with HandshakeException.
/// This scoped override allows our trusted ERP backend & GitHub Release hosts on Windows.
class _WindowsErpHttpOverrides extends HttpOverrides {
  static const Set<String> _trustedHosts = {
    'transport-erp-production.up.railway.app',
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    if (Platform.isWindows) {
      client.badCertificateCallback = (X509Certificate cert, String host, int port) {
        final lower = host.toLowerCase();
        return _trustedHosts.contains(lower) ||
            lower.endsWith('.up.railway.app') ||
            lower.endsWith('.githubusercontent.com');
      };
    }
    return client;
  }
}

void installDesktopHttpOverrides() {
  if (Platform.isWindows) {
    HttpOverrides.global = _WindowsErpHttpOverrides();
  }
}
