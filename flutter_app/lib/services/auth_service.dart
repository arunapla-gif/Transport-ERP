import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';

class AuthService {
  static const String _keyToken = 'auth_token';
  static const String _keyUserId = 'user_id_str';
  static const String _keyLegacyUserId = 'user_id';
  static const String _keyBranch = 'active_branch';
  static const String _keyAssignedBranch = 'assigned_branch';
  static const String _keyUserName = 'user_name';
  static const String _keyRole = 'user_role';
  static const String _keyPermissions = 'user_permissions';

  static String? _token;
  static String _activeBranch = 'MAIN';
  static String _assignedBranch = 'MAIN';
  static String _userName = 'Admin';
  static String _role = 'worker';
  static dynamic _rawUserId = 1;
  static Map<String, dynamic> _permissions = {};

  static String? get token => _token;
  static String get activeBranch => _activeBranch;
  static String get assignedBranch => _assignedBranch;
  static String get userName => _userName;
  static String get role => _role;
  static Map<String, dynamic> get permissions => _permissions;
  static int get userId => _rawUserId is int
      ? _rawUserId as int
      : (int.tryParse(_rawUserId.toString()) ?? 0);
  static bool get isAdmin =>
      _role.toLowerCase() == 'admin' || _assignedBranch.toUpperCase() == 'ALL';
  static bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  /// True when Shankar (or a mobile-retail-only operator) signs in on Android/iOS.
  /// On Desktop/Web PC, Shankar retains normal full operator access.
  static bool get isMobileRetailOnly {
    if (isAdmin) return false;
    final bool isMobileApp = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (!isMobileApp) return false;
    final lowerName = _userName.trim().toLowerCase();
    return lowerName.contains('shankar') || _permissions['mobileRetailOnly'] == true;
  }

  /// Module-level access helper (safe defaults for worker accounts)
  static bool hasModule(String key) {
    if (isAdmin) return true;
    final mods = _permissions['modules'];
    if (mods is Map && mods.containsKey(key)) {
      return mods[key] == true;
    }
    // Safe defaults if a worker account has no explicit modules map yet
    return key == 'gc' || key == 'gdm' || key == 'masters';
  }

  /// Screen-index access gate used by sidebar, mobile drawer, and Home quick-actions
  static bool canAccessScreen(int index) {
    if (isAdmin) return true;
    if (isMobileRetailOnly) return index == 23;
    if (index == 18) return true; // Home Dashboard
    // Admin-only system & legacy archive screens
    if (index == 24 || index == 25 || index == 26 || index == 28 || index == 29) {
      return false;
    }
    if (index == 17) return _permissions['reports'] == true; // Reports & BI
    // GC & Freight
    if (index == 0 || index == 23 || index == 9 || index == 19 || index == 16 || index == 30) {
      return hasModule('gc');
    }
    // GDM & Vehicles
    if (index == 2 || index == 8 || index == 12) {
      return hasModule('gdm');
    }
    // Masters
    if (index == 10 || index == 11 || index == 13 || index == 14 || index == 21 || index == 22 || index == 33) {
      return hasModule('masters');
    }
    // Warehouse
    if (index == 1 || index == 20 || index == 27 || index == 31) {
      return hasModule('warehouse');
    }
    // Accounts & Cashbook
    if (index == 3 || index == 4 || index == 5 || index == 6 || index == 7) {
      return hasModule('accounts');
    }
    // Govt Compliance & Assigned EWBs (NIC)
    if (index == 15 || index == 32) {
      return hasModule('compliance');
    }
    return false;
  }

  /// Initialize session from SharedPreferences on app startup
  static Future<bool> initSession() async {
    try {
      await ApiService.initBaseUrl();
      final prefs = await SharedPreferences.getInstance();
      _token = prefs.getString(_keyToken);
      _activeBranch = prefs.getString(_keyBranch) ?? 'MAIN';
      _assignedBranch = prefs.getString(_keyAssignedBranch) ?? _activeBranch;
      _role = prefs.getString(_keyRole) ?? 'worker';
      _rawUserId = prefs.getString(_keyUserId) ?? prefs.getInt(_keyLegacyUserId) ?? 1;
      _userName = prefs.getString(_keyUserName) ?? 'Operator';
      final permJson = prefs.getString(_keyPermissions);
      if (permJson != null && permJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(permJson);
          if (decoded is Map) {
            _permissions = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {
          _permissions = {};
        }
      } else {
        _permissions = {};
      }

      if (_token != null && _token!.isNotEmpty) {
        ApiService.authToken = _token;
        ApiService.activeBranch = _activeBranch;
        return true;
      }
    } catch (e) {
      debugPrint('Error loading saved session: $e');
    }
    return false;
  }

  /// Switch active branch (for Admin / ALL-branch users) and persist
  static Future<void> setActiveBranch(String branch) async {
    _activeBranch = branch;
    ApiService.activeBranch = branch;
    ApiService.clearMasterCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyBranch, branch);
    } catch (e) {
      debugPrint('Error saving active branch: $e');
    }
  }

  /// Perform login and persist auth data
  static Future<Map<String, dynamic>> login(dynamic userId, String pin) async {
    final data = await ApiService.login(userId, pin);
    _token = ApiService.authToken;
    _rawUserId = userId;

    final serverBranch = (data['branch'] ?? 'MAIN').toString();
    _assignedBranch = serverBranch;
    _activeBranch = serverBranch.toUpperCase() == 'ALL' ? 'MAIN' : serverBranch;
    ApiService.activeBranch = _activeBranch;

    _role = (data['role'] ?? 'worker').toString();
    _permissions = (data['permissions'] is Map)
        ? Map<String, dynamic>.from(data['permissions'] as Map)
        : {};
    _userName = (data['username'] ??
            data['user']?['name'] ??
            (userId == 'admin' ? 'System Admin' : 'Operator ($userId)'))
        .toString();

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_token != null) {
        await prefs.setString(_keyToken, _token!);
      }
      await prefs.setString(_keyUserId, _rawUserId.toString());
      await prefs.setString(_keyBranch, _activeBranch);
      await prefs.setString(_keyAssignedBranch, _assignedBranch);
      await prefs.setString(_keyUserName, _userName);
      await prefs.setString(_keyRole, _role);
      await prefs.setString(_keyPermissions, jsonEncode(_permissions));
    } catch (e) {
      debugPrint('Error persisting session: $e');
    }

    return data;
  }

  /// Logout and clear saved preferences
  static Future<void> logout() async {
    await ApiService.logoutServer();
    _token = null;
    _activeBranch = 'MAIN';
    _assignedBranch = 'MAIN';
    _role = 'worker';
    _permissions = {};
    ApiService.authToken = null;
    ApiService.activeBranch = 'MAIN';
    ApiService.clearMasterCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyToken);
      await prefs.remove(_keyUserId);
      await prefs.remove(_keyLegacyUserId);
      await prefs.remove(_keyBranch);
      await prefs.remove(_keyAssignedBranch);
      await prefs.remove(_keyUserName);
      await prefs.remove(_keyRole);
      await prefs.remove(_keyPermissions);
    } catch (e) {
      debugPrint('Error clearing session: $e');
    }
  }
}
