import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../services/update_service.dart';
import 'system_boot_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  // Light Slate & Indigo palette (matches System Boot & ERP workspace)
  static const Color _slate50 = Color(0xFFF8FAFC);
  static const Color _slate100 = Color(0xFFF1F5F9);
  static const Color _slate200 = Color(0xFFE2E8F0);
  static const Color _slate300 = Color(0xFFCBD5E1);
  static const Color _slate500 = Color(0xFF64748B);
  static const Color _slate700 = Color(0xFF334155);
  static const Color _slate900 = Color(0xFF0F172A);
  static const Color _indigo500 = Color(0xFF6366F1);
  static const Color _indigo600 = Color(0xFF4F46E5);
  static const Color _indigo700 = Color(0xFF4338CA);

  List<dynamic> _users = [];
  bool _isLoadingUsers = true;
  String? _errorMessage;
  String? _lastUserId;
  final FocusNode _pinFocusNode = FocusNode();

  Map<String, dynamic>? _selectedUser;
  String _pin = '';
  bool _isAuthenticating = false;
  bool _showOnScreenNumpad = false;
  String _branchFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _fetchUsers();
  }

  @override
  void dispose() {
    _pinFocusNode.dispose();
    super.dispose();
  }

  Future<void> _fetchUsers() async {
    setState(() {
      _isLoadingUsers = true;
      _errorMessage = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedLastId = prefs.getString('last_login_user_id');
      final users = await ApiService.getPublicUsers();
      final hasAdminFallback = users.any((u) => u['id']?.toString() == 'admin');
      final fullList = [
        ...users,
        if (!hasAdminFallback)
          {'id': 'admin', 'username': 'System Admin', 'role': 'admin', 'branch': 'ALL'},
      ];
      if (savedLastId != null) {
        fullList.sort((a, b) {
          final aMatch = a['id']?.toString() == savedLastId ? 0 : 1;
          final bMatch = b['id']?.toString() == savedLastId ? 0 : 1;
          return aMatch.compareTo(bMatch);
        });
      }
      if (mounted) {
        setState(() {
          _lastUserId = savedLastId;
          _users = fullList;
          _isLoadingUsers = false;
        });
      }
    } catch (e) {
      if (mounted) {
        final detail = e.toString().replaceFirst('Exception: ', '').trim();
        setState(() {
          _errorMessage = 'Unable to reach server ($detail). Check connection or Server URL.';
          _isLoadingUsers = false;
        });
      }
    }
  }

  void _handleUserSelect(Map<String, dynamic> user) {
    setState(() {
      _selectedUser = user;
      _pin = '';
      _errorMessage = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pinFocusNode.requestFocus();
    });
  }

  void _handleBackToUsers() {
    setState(() {
      _selectedUser = null;
      _pin = '';
      _errorMessage = null;
      _showOnScreenNumpad = false;
    });
  }

  void _handleKeyPress(String digit) {
    if (_isAuthenticating) return;
    if (_pin.length < 4) {
      HapticFeedback.lightImpact();
      setState(() {
        _pin += digit;
        _errorMessage = null;
      });
      if (_pin.length == 4) {
        _handleLogin();
      }
    }
  }

  void _handleDelete() {
    if (_isAuthenticating) return;
    if (_pin.isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() {
        _pin = _pin.substring(0, _pin.length - 1);
        _errorMessage = null;
      });
    }
  }

  void _handleClearPin() {
    if (_isAuthenticating) return;
    if (_pin.isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() {
        _pin = '';
        _errorMessage = null;
      });
    }
  }

  Future<void> _handleLogin() async {
    if (_pin.length != 4 || _selectedUser == null) return;

    setState(() {
      _isAuthenticating = true;
      _errorMessage = null;
    });

    try {
      await AuthService.login(_selectedUser!['id'], _pin);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('last_login_user_id', _selectedUser!['id'].toString());
      } catch (_) {}
      if (mounted) {
        final role = (_selectedUser!['role'] ?? '').toString().toUpperCase();
        final branch = (_selectedUser!['branch'] ?? '').toString().toUpperCase();
        final isAdmin = role == 'ADMIN' || branch == 'ALL';

        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => SystemBootScreen(isAdmin: isAdmin),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _pin = '';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isAuthenticating = false);
      }
    }
  }

  void _showServerConfigDialog() {
    final urlController = TextEditingController(text: ApiService.baseUrl);
    String? pingStatus;
    bool isPinging = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: _slate200),
          ),
          title: const Row(
            children: [
              Icon(Icons.dns_rounded, color: _indigo600, size: 22),
              SizedBox(width: 10),
              Text(
                'Server Endpoint Config',
                style: TextStyle(
                  color: _slate900,
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Set the backend server URL for this device (PC localhost, Android emulator, or LAN IP):',
                style: TextStyle(color: _slate500, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: urlController,
                style: const TextStyle(
                  color: _slate900,
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: _slate50,
                  hintText: 'http://192.168.1.xxx:5005/api',
                  hintStyle: const TextStyle(color: _slate500, fontSize: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _slate200),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _slate200),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _indigo500),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    backgroundColor: _slate50,
                    side: const BorderSide(color: _slate200),
                    label: const Text('Localhost (PC)', style: TextStyle(color: _slate700, fontSize: 11, fontWeight: FontWeight.w600)),
                    onPressed: () {
                      setModalState(() {
                        urlController.text = 'http://localhost:5005/api';
                        pingStatus = null;
                      });
                    },
                  ),
                  ActionChip(
                    backgroundColor: _slate50,
                    side: const BorderSide(color: _slate200),
                    label: const Text('Android Emu (10.0.2.2)', style: TextStyle(color: _slate700, fontSize: 11, fontWeight: FontWeight.w600)),
                    onPressed: () {
                      setModalState(() {
                        urlController.text = 'http://10.0.2.2:5005/api';
                        pingStatus = null;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  OutlinedButton.icon(
                    icon: isPinging
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: _indigo500),
                          )
                        : const Icon(Icons.network_ping_rounded, size: 16),
                    label: const Text('Test Ping'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _indigo600,
                      side: const BorderSide(color: _indigo600),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: isPinging
                        ? null
                        : () async {
                            setModalState(() {
                              isPinging = true;
                              pingStatus = null;
                            });
                            final original = ApiService.baseUrl;
                            ApiService.baseUrl = urlController.text.trim();
                            final ok = await ApiService.checkHealth();
                            ApiService.baseUrl = original;
                            setModalState(() {
                              isPinging = false;
                              pingStatus = ok ? 'SUCCESS: Connected!' : 'FAILED: Host Unreachable';
                            });
                          },
                  ),
                  const SizedBox(width: 12),
                  if (pingStatus != null)
                    Expanded(
                      child: Text(
                        pingStatus!,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: pingStatus!.startsWith('SUCCESS') ? const Color(0xFF059669) : const Color(0xFFE11D48),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _slate500)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _indigo600,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                final newUrl = urlController.text.trim();
                await ApiService.setCustomBaseUrl(newUrl);
                if (ctx.mounted) {
                  Navigator.of(ctx).pop();
                }
                if (mounted) {
                  setState(() {
                    _isLoadingUsers = true;
                    _errorMessage = null;
                  });
                  _fetchUsers();
                }
              },
              child: const Text('Save & Reconnect', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    ).then((_) => urlController.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final bool isDesktop = screenWidth >= 640;

    if (!isDesktop) {
      return _selectedUser == null
          ? _buildMobileProfileSheet()
          : _buildMobilePinMinimalist();
    }

    return Scaffold(
      backgroundColor: _slate50,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 576),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Logo Header
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [_indigo500, _indigo700],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: _indigo500.withValues(alpha: 0.25),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.local_shipping_rounded,
                    size: 32,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Transport ERP',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    color: _slate900,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enterprise Authentication',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: _slate500,
                  ),
                ),
                const SizedBox(height: 32),

                // Login Card (bg-white rounded-3xl border-slate-200)
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(isDesktop ? 32 : 24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: _slate200),
                    boxShadow: [
                      BoxShadow(
                        color: _slate900.withValues(alpha: 0.06),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: _selectedUser == null
                        ? _buildUserSelectionStep(isDesktop)
                        : _buildPinEntryStep(isDesktop),
                  ),
                ),

                const SizedBox(height: 20),

                // Subtle Footer Pills (Server Config + Version / Update Check)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    InkWell(
                      onTap: _showServerConfigDialog,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _slate200),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.dns_rounded, size: 13, color: _indigo600),
                            const SizedBox(width: 6),
                            Text(
                              'SERVER: ${ApiService.baseUrl.replaceAll('/api', '')}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                color: _slate500,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.settings_rounded, size: 12, color: _slate500),
                          ],
                        ),
                      ),
                    ),
                    Tooltip(
                      message: 'Click to check for Web / APK updates',
                      child: InkWell(
                        onTap: () => UpdateService.checkForUpdate(context, manual: true),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.verified_outlined, size: 13, color: _indigo600),
                              const SizedBox(width: 6),
                              Text(
                                UpdateService.buildLabel,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: _indigo700,
                                  letterSpacing: 0.3,
                                ),
                              ),
                              const SizedBox(width: 5),
                              const Icon(Icons.system_update_rounded, size: 12, color: _indigo600),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserSelectionStep(bool isDesktop) {
    return Column(
      key: const ValueKey('user-grid'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Select your profile',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: _slate900,
          ),
        ),
        const SizedBox(height: 24),
        if (_isLoadingUsers)
          const Padding(
            padding: EdgeInsets.all(32),
            child: CircularProgressIndicator(color: _indigo500, strokeWidth: 3),
          )
        else if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFE11D48),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _fetchUsers,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Retry Connection', style: TextStyle(fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _indigo600,
                    side: BorderSide(color: _indigo500.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          )
        else ...[
          if (_users.length > 3) ...[
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final opt in const [
                  ('ALL', 'All'),
                  ('MAIN', 'MAIN'),
                  ('AP_BNG', 'AP BNG'),
                ])
                  ChoiceChip(
                    label: Text(
                      opt.$2,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _branchFilter == opt.$1 ? Colors.white : _slate700,
                      ),
                    ),
                    selected: _branchFilter == opt.$1,
                    onSelected: (_) => setState(() => _branchFilter = opt.$1),
                    selectedColor: _indigo600,
                    backgroundColor: _slate100,
                    side: BorderSide(
                      color: _branchFilter == opt.$1 ? _indigo600 : _slate200,
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    showCheckmark: false,
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Builder(
            builder: (context) {
              final visibleUsers = _branchFilter == 'ALL'
                  ? _users
                  : _users.where((u) {
                      final b = (u['branch'] ?? 'MAIN').toString().toUpperCase();
                      return b == _branchFilter || b == 'ALL';
                    }).toList();
              return ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isDesktop ? 3 : 2,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                    childAspectRatio: 1.02,
                  ),
                  itemCount: visibleUsers.length,
                  itemBuilder: (context, index) {
                    final u = visibleUsers[index] as Map<String, dynamic>;
                final String username = (u['username'] ?? 'User').toString();
                final String role = (u['role'] ?? 'worker').toString();
                final String branch = (u['branch'] ?? 'MAIN').toString().toUpperCase();
                final bool isAdmin = role.toLowerCase() == 'admin';
                final bool isLastUsed = _lastUserId != null && u['id']?.toString() == _lastUserId;

                return Material(
                  color: _slate50,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    onTap: () => _handleUserSelect(u),
                    borderRadius: BorderRadius.circular(16),
                    hoverColor: _slate100,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isLastUsed ? _indigo500 : _slate200,
                          width: isLastUsed ? 1.6 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isAdmin
                                  ? const Color(0xFFFEF3C7)
                                  : const Color(0xFFEEF2FF),
                            ),
                            child: Icon(
                              Icons.account_circle_outlined,
                              size: 27,
                              color: isAdmin
                                  ? const Color(0xFFD97706)
                                  : _indigo600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: _slate900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                role.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: _slate500,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: branch == 'AP_BNG'
                                      ? const Color(0xFFFEF3C7)
                                      : const Color(0xFFD1FAE5),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  branch == 'AP_BNG' ? 'AP BNG' : branch,
                                  style: TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    color: branch == 'AP_BNG'
                                        ? const Color(0xFFB45309)
                                        : const Color(0xFF047857),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (isLastUsed) ...[
                            const SizedBox(height: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'LAST USED',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                  color: _indigo700,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildPinEntryStep(bool isDesktop) {
    final String username = (_selectedUser?['username'] ?? 'User').toString();
    final String role = (_selectedUser?['role'] ?? 'worker').toString();
    final String branch = (_selectedUser?['branch'] ?? 'MAIN').toString().toUpperCase();
    final bool isAdmin = role.toLowerCase() == 'admin';
    final bool canSubmit = _pin.length == 4 && !_isAuthenticating;
    final bool showNumpad = !isDesktop || _showOnScreenNumpad;

    return Focus(
      key: ValueKey('pin-$username'),
      focusNode: _pinFocusNode,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.backspace) {
          _handleDelete();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
          if (_pin.length == 4 && !_isAuthenticating) _handleLogin();
          return KeyEventResult.handled;
        }
        final ch = event.character;
        if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
          _handleKeyPress(ch);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _handleBackToUsers,
            icon: const Icon(Icons.arrow_back_rounded, size: 16, color: _slate500),
            label: const Text(
              'Back to Users',
              style: TextStyle(
                color: _slate500,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Selected User Avatar & Greeting
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isAdmin
                ? const Color(0xFFFEF3C7)
                : const Color(0xFFEEF2FF),
          ),
          child: Icon(
            Icons.account_circle_outlined,
            size: 36,
            color: isAdmin ? const Color(0xFFD97706) : _indigo600,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Hi, $username',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: _slate900,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              role.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: _slate500,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: branch == 'AP_BNG'
                    ? const Color(0xFFFEF3C7)
                    : branch == 'ALL'
                        ? const Color(0xFFEEF2FF)
                        : const Color(0xFFD1FAE5),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                branch == 'AP_BNG' ? 'AP BNG' : branch,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: branch == 'AP_BNG'
                      ? const Color(0xFFB45309)
                      : branch == 'ALL'
                          ? _indigo700
                          : const Color(0xFF047857),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          isDesktop && !showNumpad
              ? 'Type your 4-digit PIN on keyboard'
              : 'Enter your 4-digit PIN',
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: _slate500,
          ),
        ),
        const SizedBox(height: 20),

        // 4 Rounded PIN Boxes (click-to-focus on desktop)
        GestureDetector(
          onTap: () => _pinFocusNode.requestFocus(),
          child: ListenableBuilder(
            listenable: _pinFocusNode,
            builder: (context, _) {
              final hasFocus = _pinFocusNode.hasFocus;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(4, (i) {
                      final filled = _pin.length > i;
                      final isActive = hasFocus && i == _pin.length && !_isAuthenticating;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        width: 48,
                        height: 54,
                        decoration: BoxDecoration(
                          color: _slate50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isActive
                                ? _indigo500
                                : filled
                                    ? _indigo600.withValues(alpha: 0.6)
                                    : _slate300,
                            width: isActive ? 1.8 : 1.2,
                          ),
                          boxShadow: isActive
                              ? [
                                  BoxShadow(
                                    color: _indigo500.withValues(alpha: 0.18),
                                    blurRadius: 10,
                                  ),
                                ]
                              : null,
                        ),
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            width: filled ? 12 : 6,
                            height: filled ? 12 : 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: filled
                                  ? _slate900
                                  : isActive
                                      ? _indigo500
                                      : _slate300,
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  if (isDesktop && !showNumpad) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: hasFocus
                                ? const Color(0xFF10B981)
                                : const Color(0xFFF59E0B),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          hasFocus ? 'Keyboard active' : 'Click boxes to type PIN',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _slate500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 16),

        if (_errorMessage != null) ...[
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFE11D48),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
        ] else
          const SizedBox(height: 10),

        if (showNumpad) ...[
          // Numpad (max-w-[280px])
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.5,
              children: [
                for (var d = 1; d <= 9; d++) _buildNumKey('$d'),
                const SizedBox.shrink(),
                _buildNumKey('0'),
                _buildNumKey('del'),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ] else
          const SizedBox(height: 12),

        // Access System Button
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: canSubmit ? _handleLogin : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: canSubmit ? _indigo600 : _slate100,
              disabledBackgroundColor: _slate100,
              foregroundColor: Colors.white,
              disabledForegroundColor: _slate500,
              elevation: canSubmit ? 4 : 0,
              shadowColor: _indigo500.withValues(alpha: 0.35),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              _isAuthenticating ? 'Authenticating...' : 'Access System',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
        if (isDesktop) ...[
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: () => setState(() => _showOnScreenNumpad = !_showOnScreenNumpad),
            icon: Icon(
              _showOnScreenNumpad ? Icons.keyboard_hide_rounded : Icons.dialpad_rounded,
              size: 14,
              color: _slate500,
            ),
            label: Text(
              _showOnScreenNumpad ? 'Hide on-screen keypad' : 'Use on-screen keypad',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _slate500,
              ),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
        ],
      ),
    );
  }

  Widget _buildNumKey(String action) {
    final isDelete = action == 'del';
    return Material(
      color: _slate50,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: isDelete ? _handleDelete : () => _handleKeyPress(action),
        borderRadius: BorderRadius.circular(16),
        hoverColor: _slate100,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _slate200),
          ),
          alignment: Alignment.center,
          child: Text(
            isDelete ? '⌫' : action,
            style: TextStyle(
              fontSize: isDelete ? 18 : 20,
              fontWeight: FontWeight.w700,
              color: isDelete ? _slate500 : _slate900,
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // MOBILE 1A: FINTECH CLEAN SHEET — PROFILE SELECTOR
  // ===========================================================================
  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) {
      return parts[0].length >= 2
          ? parts[0].substring(0, 2).toUpperCase()
          : parts[0].toUpperCase();
    }
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  (Color, Color) _avatarPalette(String username, bool isAdmin) {
    if (isAdmin) return (const Color(0xFFFEF3C7), const Color(0xFFB45309));
    const palettes = [
      (Color(0xFFE0E7FF), Color(0xFF3730A3)), // Indigo
      (Color(0xFFD1FAE5), Color(0xFF047857)), // Emerald
      (Color(0xFFE0F2FE), Color(0xFF0369A1)), // Sky
      (Color(0xFFFFE4E6), Color(0xFFBE123C)), // Rose
      (Color(0xFFF3E8FF), Color(0xFF6B21A8)), // Purple
    ];
    final hash = username.codeUnits.fold<int>(0, (acc, c) => acc + c);
    return palettes[hash % palettes.length];
  }

  Widget _buildBranchPill(String branch) {
    final bool isBng = branch == 'AP_BNG';
    final bool isAll = branch == 'ALL';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: isBng
            ? const Color(0xFFFEF3C7)
            : isAll
                ? const Color(0xFFE0E7FF)
                : const Color(0xFFD1FAE5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        isBng ? 'AP BNG' : branch,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          color: isBng
              ? const Color(0xFFB45309)
              : isAll
                  ? const Color(0xFF3730A3)
                  : const Color(0xFF047857),
        ),
      ),
    );
  }

  Widget _buildMobileProfileSheet() {
    // Primary "Continue As" profile: last used user or first user
    Map<String, dynamic>? featuredUser;
    if (_users.isNotEmpty) {
      if (_lastUserId != null) {
        final match = _users.where((u) => u['id']?.toString() == _lastUserId).toList();
        featuredUser = match.isNotEmpty
            ? Map<String, dynamic>.from(match.first as Map)
            : Map<String, dynamic>.from(_users.first as Map);
      } else {
        featuredUser = Map<String, dynamic>.from(_users.first as Map);
      }
    }

    final List<Map<String, dynamic>> otherUsers = _users
        .where((u) => featuredUser == null || u['id']?.toString() != featuredUser['id']?.toString())
        .where((u) {
          if (_branchFilter == 'ALL') return true;
          final b = (u['branch'] ?? 'MAIN').toString().toUpperCase();
          return b == _branchFilter || b == 'ALL';
        })
        .map((u) => Map<String, dynamic>.from(u as Map))
        .toList();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _slate50,
        body: Column(
          children: [
            // Deep Indigo Curved Hero Header
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 14, 34),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'AP',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'AP.BELL ERP',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _errorMessage != null
                                        ? const Color(0xFFFB7185)
                                        : const Color(0xFF34D399),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  'Sivakasi • Cloud Connected',
                                  style: TextStyle(
                                    color: Color(0xFFC7D2FE),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _showServerConfigDialog,
                        tooltip: 'Server Settings',
                        icon: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.settings_rounded, color: Colors.white, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Elevated "Continue As" Card (overlaps the curved hero by 20px)
            if (!_isLoadingUsers && _errorMessage == null && featuredUser != null)
              Transform.translate(
                offset: const Offset(0, -22),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _buildMobileFeaturedCard(featuredUser),
                ),
              ),

            // Body Content (Loading / Error / Staff List)
            Expanded(
              child: _isLoadingUsers
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: _indigo600, strokeWidth: 3),
                          SizedBox(height: 14),
                          Text(
                            'Connecting to AP.BELL Cloud…',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _slate500,
                            ),
                          ),
                        ],
                      ),
                    )
                  : _errorMessage != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: const Color(0xFFFECDD3)),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.cloud_off_rounded, color: Color(0xFFE11D48), size: 36),
                                  const SizedBox(height: 12),
                                  Text(
                                    _errorMessage!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFFBE123C),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      ElevatedButton.icon(
                                        onPressed: _fetchUsers,
                                        icon: const Icon(Icons.refresh_rounded, size: 16),
                                        label: const Text('Retry'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: _indigo600,
                                          foregroundColor: Colors.white,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      OutlinedButton.icon(
                                        onPressed: _showServerConfigDialog,
                                        icon: const Icon(Icons.dns_rounded, size: 16),
                                        label: const Text('Server'),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: _slate700,
                                          side: const BorderSide(color: _slate300),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            // Section Header + Branch Filter Pills
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 16, 10),
                              child: Row(
                                children: [
                                  const Text(
                                    'STAFF PROFILES',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: _slate500,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (_users.length > 3)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final opt in const [
                                          ('ALL', 'All'),
                                          ('MAIN', 'MAIN'),
                                          ('AP_BNG', 'BNG'),
                                        ])
                                          Padding(
                                            padding: const EdgeInsets.only(left: 5),
                                            child: GestureDetector(
                                              onTap: () => setState(() => _branchFilter = opt.$1),
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: _branchFilter == opt.$1 ? _slate900 : _slate200,
                                                  borderRadius: BorderRadius.circular(7),
                                                ),
                                                child: Text(
                                                  opt.$2,
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: _branchFilter == opt.$1 ? Colors.white : _slate700,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                            ),

                            // Scrollable Full-Width Staff Profile Rows
                            Expanded(
                              child: ListView.separated(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                                itemCount: otherUsers.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 9),
                                itemBuilder: (context, index) => _buildMobileUserRow(otherUsers[index]),
                              ),
                            ),
                          ],
                        ),
            ),

            // Subtle Version & Update Footer
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: InkWell(
                  onTap: () => UpdateService.checkForUpdate(context, manual: true),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.verified_outlined, size: 13, color: _slate500),
                        const SizedBox(width: 5),
                        Text(
                          '${UpdateService.buildLabel}  •  Tap to check updates',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _slate500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileFeaturedCard(Map<String, dynamic> user) {
    final String username = (user['username'] ?? 'User').toString();
    final String role = (user['role'] ?? 'worker').toString().toUpperCase();
    final String branch = (user['branch'] ?? 'MAIN').toString().toUpperCase();
    final bool isAdmin = role == 'ADMIN';
    final (bg, fg) = _avatarPalette(username, isAdmin);

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      elevation: 0,
      child: InkWell(
        onTap: () => _handleUserSelect(user),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _slate200),
            boxShadow: [
              BoxShadow(
                color: _slate900.withValues(alpha: 0.08),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Text(
                  _initials(username),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: fg),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CONTINUE AS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: _indigo600,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: _slate900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0E7FF),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '$role • ${branch == 'AP_BNG' ? 'AP BNG' : branch}',
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF3730A3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: _indigo600,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileUserRow(Map<String, dynamic> user) {
    final String username = (user['username'] ?? 'User').toString();
    final String role = (user['role'] ?? 'worker').toString();
    final String branch = (user['branch'] ?? 'MAIN').toString().toUpperCase();
    final bool isAdmin = role.toLowerCase() == 'admin';
    final (bg, fg) = _avatarPalette(username, isAdmin);
    final String roleLabel = role.isNotEmpty
        ? '${role[0].toUpperCase()}${role.substring(1).toLowerCase()}'
        : 'Operator';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: () => _handleUserSelect(user),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _slate200),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Text(
                  _initials(username),
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: fg),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: _slate900,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      roleLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: _slate500,
                      ),
                    ),
                  ],
                ),
              ),
              _buildBranchPill(branch),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, color: _slate300, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // MOBILE 2A: BANKING MINIMALIST PIN TYPING (GPAY / APPLE STYLE)
  // ===========================================================================
  Widget _buildMobilePinMinimalist() {
    final String username = (_selectedUser?['username'] ?? 'User').toString();
    final String role = (_selectedUser?['role'] ?? 'worker').toString().toUpperCase();
    final String branch = (_selectedUser?['branch'] ?? 'MAIN').toString().toUpperCase();
    final bool isAdmin = role == 'ADMIN';
    final (bg, fg) = _avatarPalette(username, isAdmin);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              // Clean Top Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 16, 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: _isAuthenticating ? null : _handleBackToUsers,
                      icon: const Icon(Icons.arrow_back_rounded, size: 18, color: _indigo600),
                      label: const Text(
                        'Switch User',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: _indigo600,
                        ),
                      ),
                    ),
                    _buildBranchPill(branch == 'ALL' ? role : branch),
                  ],
                ),
              ),

              const Spacer(flex: 2),

              // Avatar + Name + Prompt
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Text(
                  _initials(username),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: fg),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                username,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: _slate900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Enter your 4-digit PIN',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: _slate500,
                ),
              ),

              const SizedBox(height: 26),

              // 4 Minimalist Circular PIN Dots
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (i) {
                  final filled = _pin.length > i;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutBack,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: filled ? 17 : 15,
                    height: filled ? 17 : 15,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? _indigo600 : Colors.transparent,
                      border: Border.all(
                        color: _errorMessage != null
                            ? const Color(0xFFE11D48)
                            : filled
                                ? _indigo600
                                : _slate300,
                        width: 2.2,
                      ),
                    ),
                  );
                }),
              ),

              const SizedBox(height: 18),

              // Status / Error Feedback
              SizedBox(
                height: 24,
                child: _isAuthenticating
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: _indigo600),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Verifying PIN…',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _indigo600,
                            ),
                          ),
                        ],
                      )
                    : _errorMessage != null
                        ? Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              _errorMessage!,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFE11D48),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
              ),

              const Spacer(flex: 2),

              // Borderless GPay / Apple Style Numpad
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 22),
                child: Column(
                  children: [
                    _buildMinimalPadRow(['1', '2', '3']),
                    const SizedBox(height: 10),
                    _buildMinimalPadRow(['4', '5', '6']),
                    const SizedBox(height: 10),
                    _buildMinimalPadRow(['7', '8', '9']),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildMinimalPadAction(
                          label: 'Clear',
                          onTap: _handleClearPin,
                        ),
                        _buildMinimalPadDigit('0'),
                        _buildMinimalPadAction(
                          icon: Icons.backspace_outlined,
                          onTap: _handleDelete,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMinimalPadRow(List<String> digits) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: digits.map(_buildMinimalPadDigit).toList(),
    );
  }

  Widget _buildMinimalPadDigit(String digit) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _handleKeyPress(digit),
        splashColor: _indigo500.withValues(alpha: 0.14),
        highlightColor: _slate100,
        child: SizedBox(
          width: 72,
          height: 64,
          child: Center(
            child: Text(
              digit,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w600,
                color: _slate900,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinimalPadAction({String? label, IconData? icon, required VoidCallback onTap}) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashColor: _slate200,
        child: SizedBox(
          width: 72,
          height: 64,
          child: Center(
            child: icon != null
                ? Icon(icon, size: 24, color: _slate500)
                : Text(
                    label ?? '',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _slate500,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
