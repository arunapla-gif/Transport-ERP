import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'services/auth_service.dart';
import 'services/desktop_http_overrides_stub.dart'
    if (dart.library.io) 'services/desktop_http_overrides_io.dart';
import 'services/error_reporter.dart';
import 'screens/dashboard_screen.dart';
import 'screens/login_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  installDesktopHttpOverrides();
  SemanticsBinding.instance.ensureSemantics(); // expose UI tree for accessibility & automated testing

  // Global uncaught error guards so desktop/mobile windows never silently freeze or crash
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError caught: ${details.exceptionAsString()}');
    ErrorReporter.report(
      details.exception,
      details.stack,
      source: 'FlutterError',
      contextInfo: details.context?.toDescription(),
    );
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    debugPrint('Uncaught platform error: $error');
    ErrorReporter.report(error, stack, source: 'PlatformDispatcher');
    return true;
  };

  runApp(const TransportErpApp());
}

class _DesktopScrollBehavior extends MaterialScrollBehavior {
  const _DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    if (details.controller != null) {
      return Scrollbar(
        controller: details.controller,
        thumbVisibility: true,
        interactive: true,
        child: child,
      );
    }
    return super.buildScrollbar(context, child, details);
  }
}

class TransportErpApp extends StatelessWidget {
  const TransportErpApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AP.BELL ERP',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _DesktopScrollBehavior(),
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Inter',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB), // Swiss Transport Blue
          primary: const Color(0xFF2563EB),
          secondary: const Color(0xFF64748B), // Slate Gray
          tertiary: const Color(0xFF10B981), // Semantic Green
          surface: const Color(0xFFFFFFFF),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC), // Soft gray canvas
        scrollbarTheme: ScrollbarThemeData(
          interactive: true,
          radius: const Radius.circular(8),
          thickness: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged)) {
              return 10.0;
            }
            return 7.0;
          }),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.dragged)) {
              return const Color(0xFF475569);
            }
            if (states.contains(WidgetState.hovered)) {
              return const Color(0xFF64748B);
            }
            return const Color(0xFFCBD5E1);
          }),
          trackColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged)) {
              return const Color(0xFFF1F5F9);
            }
            return Colors.transparent;
          }),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0, // Flat Swiss look
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8), // Sharper professional corners
            side: const BorderSide(color: Color(0xFFE2E8F0), width: 1), // Crisp 1px border
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF2563EB), width: 2),
          ),
          labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13, fontWeight: FontWeight.w500),
          hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          ),
        ),
      ),
      home: FutureBuilder<bool>(
        future: AuthService.initSession(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Scaffold(
              backgroundColor: const Color(0xFFF8FAFC),
              body: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF2563EB).withAlpha(15),
                            blurRadius: 20,
                            spreadRadius: 2,
                          )
                        ],
                      ),
                      child: const Icon(Icons.local_shipping_outlined, color: Color(0xFF2563EB), size: 48),
                    ),
                    const SizedBox(height: 24),
                    const SizedBox(
                      width: 24, 
                      height: 24, 
                      child: CircularProgressIndicator(color: Color(0xFF2563EB), strokeWidth: 2)
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'SWISS LOGISTICS ERP',
                      style: TextStyle(
                        color: Color(0xFF0F172A), 
                        fontSize: 16, 
                        fontWeight: FontWeight.w700, 
                        letterSpacing: 1.2
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Initializing secure session...',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                    ),
                  ],
                ),
              ),
            );
          }
          if (snapshot.data == true) {
            return const DashboardScreen();
          }
          return const LoginScreen();
        },
      ),
    );
  }
}
