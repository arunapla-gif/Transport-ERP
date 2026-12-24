import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'update_service.dart';
import '../models/consignor.dart';
import '../models/consignee.dart';
import '../models/vehicle.dart';
import '../models/lorry_supplier.dart';
import '../models/driver.dart';
import '../models/gc.dart';
import '../models/unit_model.dart';

/// Wraps [http.Client] with a global 25s timeout and converts HTML 502/503/504
/// gateway pages into clean JSON errors so jsonDecode never throws FormatException.
class _ResilientHttpClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  static const Duration _defaultTimeout = Duration(seconds: 25);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      final res = await _inner.send(request).timeout(_defaultTimeout);
      final ct = (res.headers['content-type'] ?? '').toLowerCase();
      if (res.statusCode >= 400 && !ct.contains('application/json')) {
        await res.stream.drain<void>();
        final msgText = (res.statusCode >= 502 && res.statusCode <= 504)
            ? 'Server is restarting or temporarily busy (HTTP ${res.statusCode}). Please retry in 5 seconds.'
            : 'Request failed (HTTP ${res.statusCode}). Please retry.';
        final msg = utf8.encode(jsonEncode({'error': msgText}));
        return http.StreamedResponse(
          Stream.value(msg),
          res.statusCode,
          request: res.request,
          headers: {...res.headers, 'content-type': 'application/json'},
        );
      }
      return res;
    } on TimeoutException {
      throw Exception('Connection timed out — please check your internet and retry.');
    }
  }
}

class ApiService {
  // Production Railway URL or custom compile-time URL via --dart-define=API_URL=...
  static const String _compileTimeApiUrl = String.fromEnvironment('API_URL');
  static const String _prodRailwayUrl = 'https://transport-erp-production.up.railway.app/api';
  static const String _defaultLocalUrl = 'http://localhost:5005/api';
  static const String _defaultAndroidEmulatorUrl = 'http://10.0.2.2:5005/api';

  static String baseUrl = _defaultLocalUrl;
  static String deviceId = '';
  static String deviceModel = '';
  static String deviceOs = '';

  static Future<void> _ensureDeviceId() async {
    if (deviceId.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final existing = prefs.getString('erp_device_id');
        if (existing != null && existing.trim().isNotEmpty) {
          deviceId = existing.trim();
        } else {
          final prefix = _platformLabel.substring(0, _platformLabel.length >= 3 ? 3 : _platformLabel.length).toUpperCase();
          final rnd = math.Random();
          final hex = List.generate(6, (_) => rnd.nextInt(16).toRadixString(16).toUpperCase()).join();
          deviceId = '$prefix-$hex';
          await prefs.setString('erp_device_id', deviceId);
        }
      } catch (_) {}
    }

    if (deviceModel.isEmpty) {
      try {
        final info = DeviceInfoPlugin();
        if (kIsWeb) {
          final w = await info.webBrowserInfo;
          final browser = w.browserName.name;
          final bCap = browser.isNotEmpty ? '${browser[0].toUpperCase()}${browser.substring(1)}' : 'Browser';
          deviceModel = '$bCap (${w.platform ?? 'Web'})';
          deviceOs = 'Web';
        } else if (defaultTargetPlatform == TargetPlatform.android) {
          final a = await info.androidInfo;
          deviceModel = '${a.brand.toUpperCase()} ${a.model}'.trim();
          deviceOs = 'Android ${a.version.release}';
        } else if (defaultTargetPlatform == TargetPlatform.macOS) {
          final m = await info.macOsInfo;
          deviceModel = '${m.model} (${m.computerName})'.trim();
          deviceOs = 'macOS ${m.osRelease}';
        } else if (defaultTargetPlatform == TargetPlatform.windows) {
          final w = await info.windowsInfo;
          deviceModel = w.computerName.trim();
          deviceOs = w.productName.trim();
        }
        deviceModel = _sanitizeHeaderValue(deviceModel);
        deviceOs = _sanitizeHeaderValue(deviceOs);
      } catch (_) {}
    }
    deviceId = _sanitizeHeaderValue(deviceId);
  }

  /// Strip non-ASCII / control characters (e.g. macOS curly apostrophe ’ in "Arun’s MacBook")
  /// so dart:io HttpClient and Web fetch never throw FormatException on HTTP headers.
  static String _sanitizeHeaderValue(String value) {
    return value
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll(RegExp(r'[^\x20-\x7E]'), '')
        .trim();
  }

  /// Fired whenever a GC's freight is saved/updated so mounted screens (e.g. GDM Entry)
  /// automatically refresh their linked GC freight amounts without manual reloads.
  static final ValueNotifier<int> freightChangeSignal = ValueNotifier<int>(0);

  /// Initialize Base URL based on platform or stored user preference
  static Future<void> initBaseUrl() async {
    await _ensureDeviceId();
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedUrl = prefs.getString('custom_api_base_url');
      if (savedUrl != null && savedUrl.trim().isNotEmpty) {
        baseUrl = savedUrl.trim();
        return;
      }
    } catch (_) {}

    // 1. If explicit compile-time API_URL was provided, use it
    if (_compileTimeApiUrl.isNotEmpty) {
      baseUrl = _compileTimeApiUrl;
      return;
    }

    // 2. In release/production builds, automatically route to the live cloud backend
    if (kReleaseMode) {
      baseUrl = _prodRailwayUrl;
      return;
    }

    // 3. Local development auto-detection (Android emulator vs Desktop/Web)
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      baseUrl = _defaultAndroidEmulatorUrl;
    } else {
      baseUrl = _defaultLocalUrl;
    }
  }

  /// Configure a custom backend endpoint (for LAN IPs, Physical Android/iOS, or Cloud API)
  static Future<void> setCustomBaseUrl(String newUrl) async {
    final clean = newUrl.trim();
    if (clean.isNotEmpty) {
      baseUrl = clean;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('custom_api_base_url', baseUrl);
      } catch (_) {}
    }
  }

  static final http.Client _client = _ResilientHttpClient();
  static String? authToken;
  static String activeBranch = 'MAIN';
  static VoidCallback? onUnauthorized;

  // In-memory TTL cache (5 min) for static/semi-static master lists
  static const Duration _masterCacheTtl = Duration(minutes: 5);
  static List<dynamic>? _godownsCache;
  static DateTime? _godownsCacheTime;
  static List<dynamic>? _hsnCache;
  static DateTime? _hsnCacheTime;
  static List<dynamic>? _companiesCache;
  static DateTime? _companiesCacheTime;
  static List<UnitModel>? _unitsCache;
  static DateTime? _unitsCacheTime;

  static void clearMasterCache() {
    _godownsCache = null;
    _godownsCacheTime = null;
    _hsnCache = null;
    _hsnCacheTime = null;
    _companiesCache = null;
    _companiesCacheTime = null;
    _unitsCache = null;
    _unitsCacheTime = null;
  }

  static bool _isCacheValid(DateTime? timestamp) =>
      timestamp != null && DateTime.now().difference(timestamp) < _masterCacheTtl;

  static void _handleUnauthorized(int statusCode) {
    if (statusCode == 401) {
      authToken = null;
      onUnauthorized?.call();
    }
  }

  static String get _platformLabel {
    if (kIsWeb) return 'Web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.windows:
        return 'Windows';
      case TargetPlatform.iOS:
        return 'iOS';
      default:
        return 'Desktop';
    }
  }

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'x-branch-id': activeBranch,
        'x-app-version': '${UpdateService.appVersion}+${UpdateService.appBuildNumber}',
        'x-app-platform': _platformLabel,
        if (deviceId.isNotEmpty) 'x-device-id': deviceId,
        if (deviceModel.isNotEmpty) 'x-device-model': deviceModel,
        if (deviceOs.isNotEmpty) 'x-device-os': deviceOs,
        if (authToken != null) 'Authorization': 'Bearer $authToken',
      };

  // Auth: Login with User ID (int or 'admin') and PIN
  static Future<Map<String, dynamic>> login(dynamic userId, String pin) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/login'),
          headers: _headers,
          body: jsonEncode({'userId': userId, 'pin': pin}),
        )
        .timeout(const Duration(seconds: 20));

    final data = jsonDecode(response.body);
    if (response.statusCode == 200) {
      authToken = data['token'];
      if (data['branch'] != null) {
        final b = data['branch'].toString();
        activeBranch = b.toUpperCase() == 'ALL' ? 'MAIN' : b;
      }
      return data;
    } else {
      throw Exception(data['error'] ?? 'Login failed');
    }
  }

  // Auth: Fetch Active Users for POS-style login
  static Future<List<dynamic>> getPublicUsers() async {
    final response = await _client.get(
      Uri.parse('$baseUrl/public/users'),
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch users');
    }
  }

  // Ensure authenticated
  static Future<void> _ensureAuth() async {
    if (authToken == null || authToken!.isEmpty) {
      throw Exception('Session expired or authentication required. Please log in.');
    }
  }

  // Health Check
  static Future<bool> checkHealth() async {
    try {
      final response = await _client.get(Uri.parse('$baseUrl/health')).timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  // --- CONSIGNORS ---
  static Future<Map<String, dynamic>> checkWhitebooksStatus() async {
    try {
      final uri = Uri.parse('$baseUrl/whitebooks-status');
      final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 9));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      return {'ok': false, 'message': 'HTTP ${response.statusCode}'};
    } catch (e) {
      return {'ok': false, 'message': 'Gateway timeout'};
    }
  }

  static Future<List<Consignor>> getConsignors({String query = '', int limit = 5000}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/consignors?branch=$activeBranch&page=1&limit=$limit&q=${Uri.encodeComponent(query)}');
    final response = await _client.get(uri, headers: _headers);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((item) => Consignor.fromJson(Map<String, dynamic>.from(item))).toList();
    } else {
      throw Exception('Failed to load consignors (${response.statusCode}): ${response.body}');
    }
  }

  static Future<Consignor> saveConsignor(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/consignors/$id' : '$baseUrl/consignors');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      return Consignor.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save consignor');
    }
  }

  static Future<void> deleteConsignor(int id) async {
    await _ensureAuth();
    final response = await _client.delete(Uri.parse('$baseUrl/consignors/$id'), headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete consignor');
    }
  }

  // --- CONSIGNEES ---
  static Future<List<Consignee>> getConsignees({String query = '', int limit = 5000}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/consignees?branch=$activeBranch&page=1&limit=$limit&q=${Uri.encodeComponent(query)}');
    final response = await _client.get(uri, headers: _headers);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((item) => Consignee.fromJson(Map<String, dynamic>.from(item))).toList();
    } else {
      throw Exception('Failed to load consignees (${response.statusCode}): ${response.body}');
    }
  }

  static Future<Consignee> saveConsignee(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/consignees/$id' : '$baseUrl/consignees');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      return Consignee.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save consignee');
    }
  }

  static Future<void> deleteConsignee(int id) async {
    await _ensureAuth();
    final response = await _client.delete(Uri.parse('$baseUrl/consignees/$id'), headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete consignee');
    }
  }

  // --- VEHICLES ---
  static Future<List<Vehicle>> getVehicles({String query = '', int limit = 500}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/vehicles?page=1&limit=$limit&q=${Uri.encodeComponent(query)}');
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((item) => Vehicle.fromJson(Map<String, dynamic>.from(item))).toList();
    } else {
      throw Exception('Failed to load vehicles (${response.statusCode}): ${response.body}');
    }
  }

  static Future<Vehicle> saveVehicle(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/vehicles/$id' : '$baseUrl/vehicles');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      return Vehicle.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save vehicle');
    }
  }

  static Future<void> deleteVehicle(int id) async {
    await _ensureAuth();
    final response = await _client.delete(Uri.parse('$baseUrl/vehicles/$id'), headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete vehicle');
    }
  }

  // --- LORRY SUPPLIERS ---
  static Future<List<LorrySupplier>> getLorrySuppliers({String query = '', int limit = 500}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/lorry-suppliers?limit=$limit&q=${Uri.encodeComponent(query)}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((e) => LorrySupplier.fromJson(Map<String, dynamic>.from(e))).toList();
    } else {
      throw Exception('Failed to load lorry suppliers (${response.statusCode})');
    }
  }

  static Future<LorrySupplier> saveLorrySupplier(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/lorry-suppliers/$id' : '$baseUrl/lorry-suppliers');
    final method = isUpdate ? _client.put : _client.post;
    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return LorrySupplier.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save lorry supplier');
    }
  }

  static Future<void> deleteLorrySupplier(int id) async {
    await _ensureAuth();
    final response = await _client.delete(Uri.parse('$baseUrl/lorry-suppliers/$id'), headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete lorry supplier');
    }
  }

  // --- DRIVERS ---
  static Future<List<Driver>> getDrivers({String query = ''}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/drivers?page=1&limit=50&q=$query');
    final response = await _client.get(uri, headers: _headers);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((item) => Driver.fromJson(Map<String, dynamic>.from(item))).toList();
    } else {
      throw Exception('Failed to load drivers (${response.statusCode}): ${response.body}');
    }
  }

  static Future<Driver> saveDriver(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/drivers/$id' : '$baseUrl/drivers');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      return Driver.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save driver');
    }
  }

  static Future<void> deleteDriver(int id) async {
    await _ensureAuth();
    final response = await _client.delete(Uri.parse('$baseUrl/drivers/$id'), headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete driver');
    }
  }

  // --- GOODS CONSIGNMENT (GC) ---
  static Future<String> getNextGcNumber({String mode = 'A', String? financialYear}) async {
    await _ensureAuth();
    final fyParam = (financialYear != null && financialYear.trim().isNotEmpty)
        ? '&financialYear=${Uri.encodeComponent(financialYear.trim())}'
        : '';
    final uri = Uri.parse('$baseUrl/gcs/next-number?mode=$mode&branch=$activeBranch$fyParam');
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final nextNo = decoded['nextNumber']?.toString();
      if (nextNo != null && nextNo.isNotEmpty) return nextNo;
    }
    throw Exception('Failed to fetch next GC number from server (${response.statusCode})');
  }

  static Future<List<Gc>> getGcs({
    String query = '',
    int page = 1,
    int limit = 50,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final raw = await getGcsRaw(
      query: query,
      page: page,
      limit: limit,
      fromDate: fromDate,
      toDate: toDate,
    );
    return raw.map((json) => Gc.fromJson(json)).toList();
  }

  static Future<List<dynamic>> getGcsRaw({
    String query = '',
    int page = 1,
    int limit = 50,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    await _ensureAuth();
    final fromParam = fromDate != null ? '&fromDate=${fromDate.toIso8601String().split('T')[0]}' : '';
    final toParam = toDate != null ? '&toDate=${toDate.toIso8601String().split('T')[0]}' : '';
    final uri = Uri.parse(
      '$baseUrl/gcs?branch=$activeBranch&page=$page&limit=$limit&searchQuery=${Uri.encodeComponent(query)}$fromParam$toParam',
    );
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is Map ? (decoded['data'] ?? []) : decoded;
      return rawList.map((item) => Map<String, dynamic>.from(item)).toList();
    } else {
      throw Exception('Failed to load GCs (${response.statusCode}): ${response.body}');
    }
  }

  static Future<Gc> createGc(Map<String, dynamic> data) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      freightChangeSignal.value++;
      return Gc.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to create GC');
    }
  }

  static Future<Gc> updateGc(int id, Map<String, dynamic> data) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      freightChangeSignal.value++;
      return Gc.fromJson(Map<String, dynamic>.from(decoded));
    } else {
      throw Exception(decoded['error'] ?? 'Failed to update GC');
    }
  }

  // --- REPORTS ---
  static Future<Map<String, dynamic>> getReportAggregations(String queryParams) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/reports/aggregations?$queryParams');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch report aggregations');
    }
  }

  static Future<Map<String, dynamic>> getReportGcs(String queryParams) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs?$queryParams');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch report GCs');
    }
  }

  /// Totals for every record matching [filters], not only the ones loaded on screen.
  /// [register] is 'gcs' or 'gdms'. Returns null if the server is too old to send totals.
  static Future<Map<String, dynamic>?> getRegisterSummary(
    String register,
    Map<String, String> filters,
  ) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$register').replace(queryParameters: {
      'branch': activeBranch,
      ...filters,
      'page': '1',
      'limit': '1',
      'summary': '1',
    });
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode != 200) {
      throw Exception('Failed to load totals (${response.statusCode})');
    }
    final decoded = jsonDecode(response.body);
    final summary = decoded is Map ? decoded['summary'] : null;
    return summary is Map ? Map<String, dynamic>.from(summary) : null;
  }

  static Future<Map<String, dynamic>> getReportGdms(String queryParams) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms?$queryParams');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch report GDMs');
    }
  }

  static Future<Map<String, dynamic>> getGcDetails(String gcNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs/$gcNumber');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch GC details');
    }
  }

  static Future<Map<String, dynamic>> lookupGstin(String gstin) async {
    await _ensureAuth();
    final clean = gstin.trim().toUpperCase();
    final uri = Uri.parse('$baseUrl/gst-search/$clean');
    final response = await _client.get(uri, headers: _headers);
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(decoded);
    } else {
      throw Exception(decoded['error'] ?? 'Failed to fetch GSTIN details');
    }
  }

  static Future<Map<String, dynamic>> getAssignedEWayBills({
    String company = 'BOTH',
    String? date,
  }) async {
    await _ensureAuth();
    final params = <String, String>{'company': company};
    if (date != null && date.trim().isNotEmpty) {
      params['date'] = date.trim();
    }
    final uri = Uri.parse('$baseUrl/ewaybill/assigned').replace(queryParameters: params);
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      String msg = 'Failed to fetch assigned E-Way Bills';
      try {
        msg = jsonDecode(response.body)['error'] ?? msg;
      } catch (_) {}
      throw Exception(msg);
    }
  }

  static Future<Map<String, dynamic>> getEWayBillReports({
    String company = 'ALL',
    int days = 30,
  }) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ewaybill/reports').replace(
      queryParameters: {
        'company': company,
        'days': days.toString(),
      },
    );
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      String msg = 'Failed to load E-Way Bill reports';
      try {
        msg = jsonDecode(response.body)['error'] ?? msg;
      } catch (_) {}
      throw Exception(msg);
    }
  }

  static Future<Map<String, dynamic>> fetchEWayBill(String ewbNumber, {String? company}) async {
    await _ensureAuth();
    final query = company != null && company.isNotEmpty ? '?company=$company' : '';
    final uri = Uri.parse('$baseUrl/ewaybill/$ewbNumber$query');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch E-Way Bill details');
    }
  }

  static Future<void> reassignTransporter(String ewbNo, String currentCompany, String targetCompany) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ewaybill/reassign');
    final body = jsonEncode({
      'ewbNo': ewbNo,
      'currentCompany': currentCompany,
      'targetCompany': targetCompany,
    });
    final response = await _client.post(uri, headers: _headers, body: body);
    if (response.statusCode != 200) {
      throw Exception(jsonDecode(response.body)['error'] ?? 'Failed to reassign transporter');
    }
  }

  // --- GDMs ---
  static Future<Map<String, dynamic>> getNextGdmNumber(String companyMode, {String? financialYear}) async {
    await _ensureAuth();
    final fyParam = (financialYear != null && financialYear.trim().isNotEmpty)
        ? '&financialYear=${Uri.encodeComponent(financialYear.trim())}'
        : '';
    final uri = Uri.parse('$baseUrl/gdms/next-number?branch=$activeBranch&mode=$companyMode$fyParam');
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch next GDM number (${response.statusCode})');
    }
  }

  static Future<List<dynamic>> getRecentGdms({int page = 1, int limit = 10, String query = ''}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms?branch=$activeBranch&page=$page&limit=$limit&searchQuery=${Uri.encodeComponent(query)}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded['data'] ?? [];
    } else {
      throw Exception('Failed to load recent GDMs');
    }
  }

  static Future<Map<String, dynamic>> getGdmDetails(String gdmNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms/$gdmNumber');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to load GDM');
    }
  }

  static Future<Gc> fetchGc(String gcNumber) async {
    final raw = await fetchGcRaw(gcNumber);
    return Gc.fromJson(raw);
  }

  static Future<Map<String, dynamic>> fetchGcRaw(String gcNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs/$gcNumber');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception(jsonDecode(response.body)['error'] ?? 'GC Not Found');
    }
  }

  static Future<Map<String, dynamic>> saveGdm(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/gdms/$id' : '$baseUrl/gdms');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception(jsonDecode(response.body)['error'] ?? 'Failed to save GDM');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  // --- Fastag / Vahan DL ---
  static Future<Map<String, dynamic>> verifyDL(String dlNumber, String dob) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/fastag/dl');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode({
      'dlNumber': dlNumber.replaceAll(RegExp(r'[\s-]'), ''),
      'dob': dob,
    }));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      return decoded['data'];
    } else {
      throw Exception(decoded['error'] ?? 'Failed to verify Driving License');
    }
  }

  // --- Godowns ---
  static Future<List<dynamic>> getGodowns({bool forceRefresh = false}) async {
    if (!forceRefresh && _godownsCache != null && _isCacheValid(_godownsCacheTime)) {
      return List<dynamic>.from(_godownsCache!);
    }
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godowns');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final list = List<dynamic>.from(jsonDecode(response.body) ?? []);
      _godownsCache = list;
      _godownsCacheTime = DateTime.now();
      return List<dynamic>.from(list);
    } else {
      throw Exception('Failed to fetch godowns');
    }
  }

  static Future<void> createGodown(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godowns');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to create godown');
    }
    _godownsCache = null;
  }

  static Future<void> updateGodown(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godowns/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to update godown');
    }
    _godownsCache = null;
  }

  static Future<void> deleteGodown(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godowns/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception('Failed to delete godown');
    }
    _godownsCache = null;
  }

  // --- Pincode ---
  static Future<List<dynamic>> verifyPincode(String pincode) async {
    final uri = Uri.parse('https://api.postalpincode.in/pincode/$pincode');
    final response = await _client.get(uri);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is List && decoded.isNotEmpty && decoded[0] is Map && decoded[0]['Status'] == 'Success') {
        return (decoded[0]['PostOffice'] as List?) ?? [];
      }
      return [];
    } else {
      throw Exception('Failed to fetch pincode details');
    }
  }

  // --- Warehouse Inward ---
  static Future<Map<String, dynamic>> saveWarehouseInward(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/warehouse-inward/$id' : '$baseUrl/warehouse-inward');
    final method = isUpdate ? _client.put : _client.post;

    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save warehouse entry');
    }
  }

  static Future<List<dynamic>> getRecentWarehouseInward({int limit = 1}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/warehouse-inward?limit=$limit');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['data'] != null) {
        return decoded['data'];
      }
      return decoded is List ? decoded : [];
    } else {
      throw Exception('Failed to fetch recent warehouse entries');
    }
  }

  static Future<Map<String, dynamic>> getWarehouseStatement({required String date, int page = 1, int limit = 50}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/warehouse-inward?date=$date&page=$page&limit=$limit');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      } else if (decoded is List) {
        return {'data': decoded, 'total': decoded.length, 'totalPages': 1};
      }
      return {'data': [], 'total': 0, 'totalPages': 1};
    } else {
      throw Exception('Failed to fetch warehouse statement');
    }
  }

  static Future<void> deleteWarehouseInward(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/warehouse-inward/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete warehouse inward entry');
    }
  }


  // --- Trip Settlement ---
  static Future<List<dynamic>> getTrips() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) ?? [];
    } else {
      throw Exception('Failed to fetch trips');
    }
  }

  static Future<Map<String, dynamic>> saveTrip(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save trip');
    }
  }

  static Future<String> getNextTripNumber() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips/next-number');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded['tripNumber']?.toString() ?? 'AUTO';
    }
    return 'AUTO';
  }

  static Future<Map<String, dynamic>> updateTrip(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      return decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to update trip');
    }
  }

  static Future<void> deleteTrip(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to delete trip');
    }
  }

  static Future<List<dynamic>> getGdmsUnassigned({bool all = false}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms-unassigned${all ? '?all=1' : ''}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) ?? [];
    } else {
      throw Exception('Failed to fetch unassigned GDMs');
    }
  }

  // --- Govt Compliance ---
  static Future<List<dynamic>> getPendingGdmsForCewb(String branch) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms/pending-cewb?branch=$branch');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) ?? [];
    } else {
      throw Exception('Failed to fetch pending GDMs');
    }
  }

  static Future<Map<String, dynamic>> bulkVerifyEwaybills(List<Map<String, dynamic>> ewbs) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ewaybill/bulk-verify');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode({'ewbs': ewbs}));
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      throw Exception(decoded['error'] ?? 'Failed to bulk verify E-Way bills');
    }
    return decoded;
  }

  static Future<void> bulkHealEwaybills(List<dynamic> gcs, String vehicleNo) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ewaybill/bulk-heal');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode({'gcs': gcs, 'vehicleNo': vehicleNo}));
    if (response.statusCode != 200 && response.statusCode != 202) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to auto-heal E-Way bills');
    }
  }

  static Future<Map<String, dynamic>> generateCewb(String company, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ewaybill/cewb?company=$company');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body);
    } else {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to generate CEWB');
    }
  }

  static Future<void> attachMasterCewb(List<int> gdmIds, String cewbNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gdms/attach-master-cewb');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode({
      'gdmIds': gdmIds,
      'cewbNumber': cewbNumber
    }));
    if (response.statusCode != 200) {
      throw Exception('Failed to attach Master CEWB');
    }
  }

  // --- HSN ---
  static Future<List<dynamic>> getHsnList({bool forceRefresh = false}) async {
    if (!forceRefresh && _hsnCache != null && _isCacheValid(_hsnCacheTime)) {
      return List<dynamic>.from(_hsnCache!);
    }
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/hsn');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final list = decoded is List ? List<dynamic>.from(decoded) : <dynamic>[];
      _hsnCache = list;
      _hsnCacheTime = DateTime.now();
      return List<dynamic>.from(list);
    } else {
      throw Exception('Failed to fetch HSN list');
    }
  }

  static Future<void> createHsn(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/hsn');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to create HSN');
    }
    _hsnCache = null;
  }

  static Future<void> updateHsn(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/hsn/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to update HSN');
    }
    _hsnCache = null;
  }

  static Future<void> deleteHsn(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/hsn/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete HSN');
    }
    _hsnCache = null;
  }

  static Future<Map<String, dynamic>> settleTrip(int tripId, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/trips/$tripId/settle');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to settle trip');
    }
  }

  static Future<Map<String, dynamic>> saveFreightBill(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/freight-bills');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save freight bill');
    }
  }

  static Future<Map<String, dynamic>> updateGcFreight(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs/$id/freight');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      freightChangeSignal.value++;
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      throw Exception(decoded['error'] ?? 'Failed to update GC freight');
    }
  }


  // --- Party Accounts ---
  static Future<Map<String, dynamic>> getPartyLedger(
    String partyType,
    String partyId, {
    int page = 1,
    int limit = 50,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    await _ensureAuth();
    final fromParam = fromDate != null ? '&fromDate=${fromDate.toIso8601String().split('T')[0]}' : '';
    final toParam = toDate != null ? '&toDate=${toDate.toIso8601String().split('T')[0]}' : '';
    final uri = Uri.parse('$baseUrl/party-ledger/$partyType/$partyId?page=$page&limit=$limit$fromParam$toParam');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) ?? {};
    } else {
      throw Exception('Failed to fetch party ledger');
    }
  }

  static Future<void> savePartyPayment(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/party-payments');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to record payment');
    }
  }



  static Future<Map<String, dynamic>> getDriversPaginated({int page = 1, int limit = 50, String q = ''}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/drivers?page=$page&limit=$limit&q=${Uri.encodeComponent(q)}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded;
    } else {
      throw Exception('Failed to fetch drivers');
    }
  }

  static Future<void> createDriver(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/drivers');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to create driver');
    }
  }

  static Future<void> updateDriver(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/drivers/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to update driver');
    }
  }



  static Future<List<dynamic>> getParties(String endpoint, {int page = 1, int limit = 50, String q = ''}) async {
    final res = await getPartiesPaginated(endpoint, page: page, limit: limit, q: q);
    return res['data'] as List<dynamic>;
  }

  static Future<Map<String, dynamic>> getPartiesPaginated(String endpoint, {int page = 1, int limit = 50, String q = ''}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint?branch=$activeBranch&page=$page&limit=$limit&q=${Uri.encodeComponent(q)}');
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is List) {
        return {
          'data': decoded,
          'total': decoded.length,
          'hasMore': false,
        };
      }
      final List<dynamic> list = decoded['data'] ?? [];
      return {
        'data': list,
        'total': decoded['total'] ?? list.length,
        'hasMore': decoded['hasMore'] == true,
      };
    } else {
      throw Exception('Failed to fetch $endpoint');
    }
  }

  static Future<Map<String, dynamic>> getPartyDuplicates(String endpoint) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint/duplicates');
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw Exception('Failed to scan duplicate $endpoint');
  }

  static Future<Map<String, dynamic>> mergeParties(
      String endpoint, int keepId, List<int> mergeIds) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint/merge');
    final response = await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({'keepId': keepId, 'mergeIds': mergeIds}),
    );
    _handleUnauthorized(response.statusCode);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return decoded;
    }
    throw Exception(decoded['error'] ?? 'Failed to merge $endpoint');
  }

  static Future<void> restoreParty(String endpoint, int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint/$id/restore');
    final response = await _client.put(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode != 200) {
      throw Exception('Failed to restore party');
    }
  }

  static Future<Map<String, dynamic>> trackVehicleFastag(String vehicleNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/fastag/track');
    final response = await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({'vehicleNumber': vehicleNumber}),
    );
    _handleUnauthorized(response.statusCode);
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
    } else {
      throw Exception(decoded['error'] ?? 'Failed to track vehicle FASTag');
    }
  }

  static Future<void> createParty(String endpoint, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to create party');
    }
  }

  static Future<void> updateParty(String endpoint, int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to update party');
    }
  }

  static Future<void> deleteParty(String endpoint, int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/$endpoint/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception('Failed to delete party');
    }
  }

  static Future<Map<String, dynamic>> verifyGST(String gstin) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/appyflow-gst/$gstin');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      try {
        final decoded = jsonDecode(response.body);
        final errMsg = decoded['message'] ?? decoded['error']?.toString() ?? 'Failed to verify GST. Raw: ${response.body}';
        throw Exception(errMsg);
      } catch (e) {
        if (e is FormatException) {
          throw Exception('Failed to verify GST: ${response.statusCode}. Raw: ${response.body}');
        }
        rethrow;
      }
    }
  }

  // --- Company Master ---
  static Future<List<dynamic>> getCompanies({bool forceRefresh = false}) async {
    if (!forceRefresh && _companiesCache != null && _isCacheValid(_companiesCacheTime)) {
      return List<dynamic>.from(_companiesCache!);
    }
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/companies');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final list = decoded is List ? List<dynamic>.from(decoded) : <dynamic>[];
      _companiesCache = list;
      _companiesCacheTime = DateTime.now();
      return List<dynamic>.from(list);
    } else {
      throw Exception('Failed to fetch companies');
    }
  }

  static Future<Map<String, dynamic>> saveCompany(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/companies/$id' : '$baseUrl/companies');
    final response = isUpdate
        ? await _client.put(uri, headers: _headers, body: jsonEncode(data))
        : await _client.post(uri, headers: _headers, body: jsonEncode(data));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200 || response.statusCode == 201) {
      _companiesCache = null;
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save company');
    }
  }

  static Future<void> deleteCompany(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/companies/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to delete company');
    }
    _companiesCache = null;
  }


  // --- Daily Accounts ---
  static Future<Map<String, dynamic>> getDailyTransactions({
    int page = 1,
    int limit = 50,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    await _ensureAuth();
    final fromParam = fromDate != null ? '&fromDate=${fromDate.toIso8601String().split('T')[0]}' : '';
    final toParam = toDate != null ? '&toDate=${toDate.toIso8601String().split('T')[0]}' : '';
    final uri = Uri.parse('$baseUrl/daily-transactions?page=$page&limit=$limit$fromParam$toParam');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) ?? {};
    } else {
      throw Exception('Failed to fetch daily transactions');
    }
  }

  static Future<void> saveDailyTransaction(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/daily-transactions');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to record transaction');
    }
  }

  static Future<bool> checkHealthForUrl(String candidateUrl) async {
    try {
      final clean = candidateUrl.trim().replaceAll(RegExp(r'/+$'), '');
      if (clean.isEmpty) return false;
      final res = await http.get(Uri.parse('$clean/health')).timeout(const Duration(seconds: 5));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<void> deleteDailyTransaction(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/daily-transactions/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception('Failed to delete transaction');
    }
  }

  // Get vehicles for search panel
  static Future<Map<String, dynamic>> getVehiclesPaginated({int page = 1, int limit = 50, String q = ''}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/vehicles?page=$page&limit=$limit&q=${Uri.encodeComponent(q)}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is List) return {'data': decoded, 'hasMore': false, 'total': decoded.length};
      return {'data': const [], 'hasMore': false, 'total': 0};
    } else {
      throw Exception('Failed to fetch vehicles');
    }
  }

  static Future<void> createVehicle(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/vehicles');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200 && response.statusCode != 201) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to create vehicle');
    }
  }

  static Future<void> updateVehicle(int id, Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/vehicles/$id');
    final response = await _client.put(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode != 200) {
      final decoded = jsonDecode(response.body);
      throw Exception(decoded['error'] ?? 'Failed to update vehicle');
    }
  }



  static Future<Map<String, dynamic>> fetchRcDetails(String vehicleNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/fastag/rc');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode({'vehicleNumber': vehicleNumber}));
    final decoded = jsonDecode(response.body);
    if (response.statusCode == 200) {
      return decoded['data'] ?? decoded;
    } else {
      throw Exception(decoded['error'] ?? 'Failed to fetch RC details');
    }
  }

  // --- UNITS ---
  static Future<List<UnitModel>> getUnits({bool forceRefresh = false}) async {
    if (!forceRefresh && _unitsCache != null && _isCacheValid(_unitsCacheTime)) {
      return List<UnitModel>.from(_unitsCache!);
    }
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/units');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is List ? decoded : (decoded['data'] ?? []);
      final list = rawList.map((item) => UnitModel.fromJson(Map<String, dynamic>.from(item))).toList();
      _unitsCache = list;
      _unitsCacheTime = DateTime.now();
      return List<UnitModel>.from(list);
    } else {
      return [];
    }
  }

  static Future<Map<String, dynamic>> saveUnit(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/units/$id' : '$baseUrl/units');
    final response = isUpdate
        ? await _client.put(uri, headers: _headers, body: jsonEncode(data))
        : await _client.post(uri, headers: _headers, body: jsonEncode(data));
    if (response.statusCode == 200 || response.statusCode == 201) {
      _unitsCache = null;
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to save unit');
    }
  }

  static Future<void> deleteUnit(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/units/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to delete unit');
    }
    _unitsCache = null;
  }

  // --- CITIES / STATIONS MASTER ---
  static List<Map<String, dynamic>>? _citiesCache;
  static DateTime? _citiesCacheTime;

  static Future<List<Map<String, dynamic>>> getCities({bool forceRefresh = false}) async {
    if (!forceRefresh && _citiesCache != null && _isCacheValid(_citiesCacheTime)) {
      return List<Map<String, dynamic>>.from(_citiesCache!);
    }
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/cities');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List rawList = decoded is List ? decoded : (decoded['data'] ?? []);
      final list = rawList.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      _citiesCache = list;
      _citiesCacheTime = DateTime.now();
      return List<Map<String, dynamic>>.from(list);
    }
    return _citiesCache != null ? List<Map<String, dynamic>>.from(_citiesCache!) : [];
  }

  static Future<Map<String, dynamic>> createCity(
    String name, {
    String? state,
    String? aliases,
    bool isHub = false,
  }) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/cities');
    final response = await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({
        'name': name,
        if (state != null && state.isNotEmpty) 'state': state,
        if (aliases != null && aliases.isNotEmpty) 'aliases': aliases,
        'isHub': isHub,
      }),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      _citiesCache = null;
      final decoded = jsonDecode(response.body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : {'name': name.toUpperCase()};
    }
    throw Exception('Failed to save city');
  }

  // --- ADMIN & SESSIONS ---
  static Future<List<dynamic>> getAdminUsers() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/admin/users');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is List ? decoded : [];
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to fetch users');
    }
  }

  static Future<Map<String, dynamic>> saveAdminUser(Map<String, dynamic> data, {int? id}) async {
    await _ensureAuth();
    final isUpdate = id != null && id > 0;
    final uri = Uri.parse(isUpdate ? '$baseUrl/admin/users/$id' : '$baseUrl/admin/users');
    final method = isUpdate ? _client.put : _client.post;
    final response = await method(uri, headers: _headers, body: jsonEncode(data));
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 || response.statusCode == 201) {
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      throw Exception(decoded['error'] ?? 'Failed to save user');
    }
  }

  static Future<void> deleteAdminUser(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/admin/users/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to delete user');
    }
  }

  static Future<List<dynamic>> getAdminSessions() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/admin/sessions');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is List ? decoded : [];
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to fetch sessions');
    }
  }

  static Future<void> revokeAdminSession(int id) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/admin/sessions/$id');
    final response = await _client.delete(uri, headers: _headers);
    if (response.statusCode != 200 && response.statusCode != 204) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to revoke session');
    }
  }

  static String getAdminBackupUrl() {
    final token = authToken ?? '';
    return '$baseUrl/admin/backup?token=$token';
  }

  static String getAdminJsonBackupUrl() {
    final token = authToken ?? '';
    return '$baseUrl/admin/backup-json?token=$token';
  }

  // --- AUDIT LOGS ---
  static Future<List<dynamic>> getAuditLogs({String? search, String? action, int limit = 500}) async {
    await _ensureAuth();
    final queryParams = <String, String>{
      'limit': limit.toString(),
      if (search != null && search.isNotEmpty) 'search': search,
      if (action != null && action != 'ALL') 'action': action,
    };
    final uri = Uri.parse('$baseUrl/audit-logs').replace(queryParameters: queryParams);
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is List ? decoded : [];
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to fetch audit logs');
    }
  }

  // --- SYSTEM HEALTH & TECHNOLOGY USAGE ---
  static Future<Map<String, dynamic>> getSystemHealth() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/system/health');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      return {};
    }
  }

  static Future<List<dynamic>> getSystemHealthHistory() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/system/health/history');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['data'] is List) {
        return decoded['data'];
      }
      return decoded is List ? decoded : [];
    } else {
      return [];
    }
  }

  static Future<Map<String, dynamic>> getUsageStats() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/usage/stats');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      return {};
    }
  }

  static Future<Map<String, dynamic>> runSandboxTest() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/usage/sandbox-test');
    final response = await _client.post(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Sandbox test failed');
    }
  }

  // --- Godown Planner & AI ---
  /// With [includeDrafts], rows also carry draftGCs / draftArticles / draftWeight for goods
  /// held on a draft GDM. Rows can then have draft goods only (totalGCs == 0).
  static Future<List<dynamic>> getGodownStock({bool includeDrafts = false}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godown-stock${includeDrafts ? '?includeDrafts=1' : ''}');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is List ? decoded : [];
    } else {
      throw Exception('Failed to fetch godown stock');
    }
  }

  static Future<Map<String, dynamic>> queryGodownAi(Map<String, dynamic> payload) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/godown-ai');
    final response = await _client.post(uri, headers: _headers, body: jsonEncode(payload));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? decoded['reply'] ?? 'Failed to query Godown AI');
    }
  }

  // --- Legacy MDB Access ---
  static Future<List<String>> getLegacyCompanies() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/legacy-mdb/companies');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final raw = decoded['companies'];
      if (raw is List) {
        return raw.map((e) => e.toString()).toList();
      }
      return [];
    } else {
      throw Exception('Failed to load MS Access folders');
    }
  }

  static Future<List<String>> getLegacyFinancialYears(String company) async {
    await _ensureAuth();
    final encoded = Uri.encodeComponent(company);
    final uri = Uri.parse('$baseUrl/legacy-mdb/$encoded/financial-years');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final raw = decoded['years'];
      if (raw is List) {
        return raw.map((e) => e.toString()).toList();
      }
      return [];
    } else {
      return [];
    }
  }

  static Future<List<dynamic>> getLegacyMdbData(String company, String tab, {String? fy}) async {
    await _ensureAuth();
    final encComp = Uri.encodeComponent(company);
    final query = (fy != null && fy.isNotEmpty) ? '?fy=${Uri.encodeComponent(fy)}' : '';
    final uri = Uri.parse('$baseUrl/legacy-mdb/$encComp/$tab$query');
    final response = await _client.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final data = decoded['data'];
      return data is List ? data : [];
    } else {
      throw Exception('Failed to load $tab data from MS Access');
    }
  }

  // --- Remote Scanner Hub ---
  static Future<void> pushRemoteScan(String code, String data) async {
    final uri = Uri.parse('$baseUrl/scanner/push');
    final response = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'code': code, 'data': data}),
    );
    if (response.statusCode != 200) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to send scan to PC');
    }
  }

  static Future<Map<String, dynamic>> pollRemoteScan(String code) async {
    final uri = Uri.parse('$baseUrl/scanner/poll?code=${Uri.encodeComponent(code)}');
    final response = await _client.get(uri);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      return {'status': 'waiting'};
    }
  }

  // --- Retail Quick Bill AI Photo Scan (Gemini Vision) ---
  static Future<Map<String, dynamic>> scanRetailBill(
    String imageBase64, {
    String mimeType = 'image/jpeg',
  }) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/scan-retail-bill');
    final response = await _client
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({
            'imageBase64': imageBase64,
            'mimeType': mimeType,
          }),
        )
        .timeout(const Duration(seconds: 30));
    _handleUnauthorized(response.statusCode);
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 && decoded is Map) {
      return Map<String, dynamic>.from(decoded['data'] ?? decoded);
    } else {
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Could not scan bill photo (${response.statusCode})');
    }
  }

  // --- Warehouse Intelligence & Analytics ---
  static Future<Map<String, dynamic>> getWarehouseIntelligence({
    String fy = 'ALL',
    String partyType = 'consignor',
  }) async {
    await _ensureAuth();
    final uri = Uri.parse(
      '$baseUrl/warehouse-intelligence?fy=${Uri.encodeComponent(fy)}&partyType=${Uri.encodeComponent(partyType)}',
    );
    final response = await _client.get(uri, headers: _headers);
    _handleUnauthorized(response.statusCode);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } else {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception(decoded['error'] ?? 'Failed to load warehouse intelligence (${response.statusCode})');
    }
  }

  // --- AI Insights & Operator Audit (Admin Only) ---
  static Future<Map<String, dynamic>> getAiInsightsSummary({
    int days = 7,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    await _ensureAuth();
    final fromParam = fromDate != null ? '&fromDate=${fromDate.toIso8601String().split('T')[0]}' : '';
    final toParam = toDate != null ? '&toDate=${toDate.toIso8601String().split('T')[0]}' : '';
    final uri = Uri.parse('$baseUrl/ai-insights/summary?days=$days$fromParam$toParam');
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 25));
    _handleUnauthorized(response.statusCode);
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 && decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    } else {
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to load AI Insights (${response.statusCode})');
    }
  }

  static Future<String> askAiInsights(String question, {int days = 30}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ai-insights/ask');
    final response = await _client
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({'question': question, 'days': days}),
        )
        .timeout(const Duration(seconds: 35));
    _handleUnauthorized(response.statusCode);
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 && decoded is Map) {
      return (decoded['answer'] ?? '').toString();
    } else {
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'AI query failed (${response.statusCode})');
    }
  }

  /// Fire-and-forget print/share audit logger (never blocks or throws UI errors)
  static void logPrintEvent(String fileNameOrId, {String mode = 'PRINT'}) {
    final upper = fileNameOrId.toUpperCase();
    final isGdm = upper.contains('GDM');
    final match = RegExp(r'(AP|BELL|RET)[-_]?(\d{3,6})').firstMatch(upper);
    final entityId = match != null ? '${match.group(1)}-${match.group(2)}' : fileNameOrId.replaceAll('.pdf', '');
    final entity = isGdm ? 'GDMS' : 'GCS';
    () async {
      try {
        await _ensureAuth();
        await _client.post(
          Uri.parse('$baseUrl/audit/print-event'),
          headers: _headers,
          body: jsonEncode({'entity': entity, 'entityId': entityId, 'mode': mode}),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }();
  }

  /// Admin-only complete chronological lifeline of a GC
  static Future<Map<String, dynamic>> getGcLifeline(String gcNumber) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/gcs/${Uri.encodeComponent(gcNumber)}/lifeline');
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    _handleUnauthorized(response.statusCode);
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 && decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    } else {
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to load GC lifeline (${response.statusCode})');
    }
  }

  /// Admin-only remote force-logout for a user/device
  static Future<void> revokeDeviceSession(String username, {String? deviceId}) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ai-insights/revoke-device');
    final response = await _client
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({'username': username, 'deviceId': deviceId}),
        )
        .timeout(const Duration(seconds: 15));
    _handleUnauthorized(response.statusCode);
    if (response.statusCode != 200) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to revoke session (${response.statusCode})');
    }
  }

  /// Lightweight Connected Devices list for Admin Controls
  static Future<List<dynamic>> getConnectedDevices() async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ai-insights/devices');
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    _handleUnauthorized(response.statusCode);
    final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
    if (response.statusCode == 200 && decoded is Map) {
      return List<dynamic>.from(decoded['devices'] ?? []);
    } else {
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to load connected devices (${response.statusCode})');
    }
  }

  /// Best-effort server-side session cleanup on logout
  static Future<void> logoutServer() async {
    if (authToken == null) return;
    try {
      final uri = Uri.parse('$baseUrl/logout');
      await _client.post(uri, headers: _headers).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Best-effort only; local logout always proceeds
    }
  }

  /// Admin-only custom nickname for any device
  static Future<void> renameDevice(String targetDeviceId, String nickname) async {
    await _ensureAuth();
    final uri = Uri.parse('$baseUrl/ai-insights/rename-device');
    final response = await _client
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({'deviceId': targetDeviceId, 'nickname': nickname}),
        )
        .timeout(const Duration(seconds: 15));
    _handleUnauthorized(response.statusCode);
    if (response.statusCode != 200) {
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      throw Exception((decoded is Map ? decoded['error'] : null) ?? 'Failed to rename device (${response.statusCode})');
    }
  }
}
