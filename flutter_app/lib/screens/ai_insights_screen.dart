import 'package:flutter/material.dart';
import '../services/api_service.dart';

class AiInsightsScreen extends StatefulWidget {
  const AiInsightsScreen({super.key});

  @override
  State<AiInsightsScreen> createState() => _AiInsightsScreenState();
}

class _AiInsightsScreenState extends State<AiInsightsScreen> {
  int _selectedDays = 7;
  int _activeTab = 0; // 0 = Operator Audit, 1 = Business Intelligence, 2 = Ask My ERP
  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _data;

  // Ask My ERP chat state
  final TextEditingController _askController = TextEditingController();
  final ScrollController _chatScroll = ScrollController();
  bool _isAsking = false;
  final List<Map<String, String>> _messages = [
    {
      'role': 'ai',
      'text':
          'Vanakkam! Ask me anything about AP & BELL — operator mistakes, ₹0 freight GCs, route profitability, party balances, or stuck godown stock. Tap a quick prompt below or type in English / Tanglish.',
    }
  ];

  static const List<String> _quickPrompts = [
    'Which GCs this week have ₹0 freight?',
    'How did operators perform?',
    'Most profitable route right now?',
    'Which consignors stopped booking recently?',
  ];

  @override
  void initState() {
    super.initState();
    _loadInsights();
  }

  @override
  void dispose() {
    _askController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> _loadInsights() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await ApiService.getAiInsightsSummary(days: _selectedDays);
      if (mounted) {
        setState(() {
          _data = res;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _sendQuestion([String? preset]) async {
    final q = (preset ?? _askController.text).trim();
    if (q.isEmpty || _isAsking) return;
    if (preset == null) _askController.clear();

    setState(() {
      _messages.add({'role': 'user', 'text': q});
      _isAsking = true;
    });
    _scrollToBottom();

    try {
      final ans = await ApiService.askAiInsights(q, days: _selectedDays < 30 ? 30 : _selectedDays);
      if (mounted) {
        setState(() {
          _messages.add({'role': 'ai', 'text': ans});
          _isAsking = false;
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add({
            'role': 'ai',
            'text': 'Error: ${e.toString().replaceFirst('Exception: ', '')}',
          });
          _isAsking = false;
        });
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScroll.hasClients) {
        _chatScroll.animateTo(
          _chatScroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _fmtMoney(dynamic val) {
    final n = double.tryParse(val?.toString() ?? '0') ?? 0;
    final neg = n < 0;
    final abs = n.abs().round().toString();
    // Indian comma grouping
    String formatted;
    if (abs.length <= 3) {
      formatted = abs;
    } else {
      final last3 = abs.substring(abs.length - 3);
      var rest = abs.substring(0, abs.length - 3);
      final parts = <String>[];
      while (rest.length > 2) {
        parts.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) parts.insert(0, rest);
      formatted = '${parts.join(',')},$last3';
    }
    return '${neg ? '-' : ''}₹$formatted';
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 750;
    final audit = (_data?['audit'] as Map<String, dynamic>?) ?? {};
    final totalRedFlags = (audit['unpricedCount'] ?? 0) +
        (audit['missingCewbCount'] ?? 0) +
        (audit['retailAsRegularCount'] ?? 0) +
        (audit['redFlagLogCount'] ?? 0);

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Column(
        children: [
          // Top Dark Navy AI Banner
          Container(
            padding: EdgeInsets.fromLTRB(isMobile ? 12 : 20, isMobile ? 12 : 16, isMobile ? 12 : 20, isMobile ? 12 : 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF0F172A), Color(0xFF1E1B4B)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: isMobile ? 36 : 42,
                  height: isMobile ? 36 : 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.4)),
                  ),
                  child: const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA5B4FC), size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'AI Insights & Audit',
                            style: TextStyle(
                              fontSize: isMobile ? 15 : 18,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              'OWNER',
                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFF6EE7B7), letterSpacing: 0.6),
                            ),
                          ),
                        ],
                      ),
                      if (!isMobile)
                        const Text(
                          'Operator discipline audit, route profitability & live Gemini ERP analyst',
                          style: TextStyle(fontSize: 12, color: Color(0xFFCBD5E1), fontWeight: FontWeight.w500),
                        ),
                    ],
                  ),
                ),
                // Days Selector
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [7, 14, 30].map((d) {
                      final active = _selectedDays == d;
                      return InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () {
                          if (_selectedDays != d) {
                            setState(() => _selectedDays = d);
                            _loadInsights();
                          }
                        },
                        child: Container(
                          padding: EdgeInsets.symmetric(horizontal: isMobile ? 7 : 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: active ? const Color(0xFF6366F1) : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            '${d}D',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: active ? Colors.white : const Color(0xFFCBD5E1),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: _isLoading ? null : _loadInsights,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(Icons.refresh_rounded, color: Colors.white, size: 18),
                  ),
                ),
              ],
            ),
          ),

          // 3-Tab Switcher
          Container(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 20, vertical: 8),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildTabBtn(
                    0,
                    isMobile ? 'Audit' : 'Operator Audit',
                    Icons.shield_outlined,
                    badge: totalRedFlags > 0 ? '$totalRedFlags' : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildTabBtn(
                    1,
                    isMobile ? 'BI Profit' : 'Business Intelligence',
                    Icons.insights_rounded,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildTabBtn(
                    2,
                    isMobile ? 'Ask AI' : 'Ask My ERP',
                    Icons.chat_bubble_outline_rounded,
                  ),
                ),
              ],
            ),
          ),

          // Main Content
          Expanded(
            child: _activeTab == 2
                ? _buildAskTab(isMobile)
                : _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF4F46E5)))
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.error_outline_rounded, size: 38, color: Color(0xFFEF4444)),
                                  const SizedBox(height: 10),
                                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                  const SizedBox(height: 12),
                                  ElevatedButton(
                                    onPressed: _loadInsights,
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _loadInsights,
                            child: _activeTab == 0 ? _buildAuditTab(isMobile) : _buildBiTab(isMobile),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBtn(int index, String label, IconData icon, {String? badge}) {
    final active = _activeTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _activeTab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: active ? Colors.white : const Color(0xFF475569)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: active ? Colors.white : const Color(0xFF334155),
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(badge, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: Colors.white)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TAB 1: OPERATOR AUDIT
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildAuditTab(bool isMobile) {
    final audit = (_data?['audit'] as Map<String, dynamic>?) ?? {};
    final score = (audit['disciplineScore'] ?? 100) as int;
    final unpriced = (audit['unpricedToPayGcs'] as List?) ?? [];
    final retailAsReg = (audit['retailAsRegularGcs'] as List?) ?? [];
    final missingCewb = (audit['missingCewbGdms'] as List?) ?? [];
    final redLogs = (audit['redFlagLogs'] as List?) ?? [];
    final operators = (audit['operatorScorecards'] as List?) ?? [];
    final devices = (_data?['devices'] as List?) ?? [];
    final coaching = (_data?['coachingSummary'] ?? '').toString();

    final scoreColor = score >= 85
        ? const Color(0xFF34D399)
        : score >= 70
            ? const Color(0xFFFBBF24)
            : const Color(0xFFF87171);

    final kpiCards = [
      // Discipline Score Card
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF1E293B)]),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('ERP DISCIPLINE SCORE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF94A3B8), letterSpacing: 0.6)),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('$score', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: scoreColor)),
                const Text(' / 100', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: score / 100.0,
                minHeight: 5,
                backgroundColor: Colors.white.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation<Color>(scoreColor),
              ),
            ),
          ],
        ),
      ),
      _buildStatCard('UNPRICED ₹0 TO-PAY', '${audit['unpricedCount'] ?? 0} GCs', 'Dispatched / booked at ₹0', const Color(0xFFEF4444)),
      _buildStatCard('EWB AUTO-FETCH', '${audit['ewbFetchRate'] ?? 0}%', '${audit['ewbCount'] ?? 0} of ${audit['gcCount'] ?? 0} GCs', const Color(0xFFD97706)),
      _buildStatCard('SENSITIVE AUDIT LOGS', '${audit['redFlagLogCount'] ?? 0} Alerts', 'Freight drops, voids & EWB blocks', const Color(0xFF4F46E5)),
    ];

    return ListView(
      padding: EdgeInsets.all(isMobile ? 12 : 20),
      children: [
        // KPI Grid
        if (isMobile)
          Column(
            children: [
              kpiCards[0],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: kpiCards[1]),
                  const SizedBox(width: 8),
                  Expanded(child: kpiCards[2]),
                ],
              ),
              const SizedBox(height: 8),
              kpiCards[3],
            ],
          )
        else
          Row(
            children: [
              for (int i = 0; i < kpiCards.length; i++) ...[
                Expanded(child: kpiCards[i]),
                if (i < kpiCards.length - 1) const SizedBox(width: 12),
              ]
            ],
          ),

        const SizedBox(height: 12),

        // AI Coaching Summary Banner
        if (coaching.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFC7D2FE)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: const Color(0xFF4F46E5), borderRadius: BorderRadius.circular(8)),
                  alignment: Alignment.center,
                  child: const Text('AI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 11)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('AI Coaching Brief', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF312E81))),
                      const SizedBox(height: 3),
                      Text(coaching, style: const TextStyle(fontSize: 12.5, height: 1.45, color: Color(0xFF1E293B), fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 14),

        // Active Red Flags Card
        _buildSectionCard(
          title: 'ACTIVE RED FLAGS (LAST ${_selectedDays}D)',
          child: (unpriced.isEmpty && missingCewb.isEmpty && retailAsReg.isEmpty && redLogs.isEmpty)
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No operator red flags in this period — great discipline!', style: TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.w700)),
                )
              : Column(
                  children: [
                    ...unpriced.take(6).map((g) => _buildFlagTile(
                          tag: '₹0 FREIGHT',
                          accent: const Color(0xFFEF4444),
                          title: '${g['gcNumber']} • ${g['consignee']}',
                          subtitle: '${g['cases']} cases • ${g['city']} • ${g['gdmNumber'] != null ? 'GDM ${g['gdmNumber']}' : g['status']}',
                        )),
                    ...missingCewb.take(4).map((m) => _buildFlagTile(
                          tag: 'MISSING CEWB',
                          accent: const Color(0xFFD97706),
                          title: 'GDM ${m['gdmNumber']} (${m['vehicle']})',
                          subtitle: '${m['ewbCount']} EWBs loaded without CEWB • Dest: ${m['destination']}',
                        )),
                    ...retailAsReg.take(4).map((r) => _buildFlagTile(
                          tag: 'RETAIL AS REGULAR',
                          accent: const Color(0xFF7C3AED),
                          title: '${r['gcNumber']} • ${r['consignee']}',
                          subtitle: '${r['cases']} cases • Godown ${r['godown']} • ${r['freightType']} ${_fmtMoney(r['freightTotal'])} • No GSTIN',
                        )),
                    ...redLogs.take(5).map((l) => _buildFlagTile(
                          tag: (l['action'] ?? 'AUDIT').toString().replaceAll('_', ' '),
                          accent: const Color(0xFFDC2626),
                          title: '${l['entityId']} • Operator: ${l['username']}',
                          subtitle: (l['details'] ?? '').toString(),
                        )),
                  ],
                ),
        ),

        const SizedBox(height: 14),

        // Per-Operator Scorecard
        _buildSectionCard(
          title: 'OPERATOR SCORECARD (AUDIT LOGS)',
          child: operators.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('No operator activity logged in this period yet.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                )
              : Column(
                  children: operators.map((op) {
                    final opScore = (op['score'] ?? 100) as int;
                    final col = opScore >= 85 ? const Color(0xFF059669) : const Color(0xFFD97706);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${op['username']} (${op['branch']})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                                const SizedBox(height: 2),
                                Text(
                                  '${op['creates']} creates • ${op['updates']} edits • ${op['deletes']} voids • ${op['freightReduced']} freight drops',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: col.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('$opScore / 100', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: col)),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),

        const SizedBox(height: 14),

        // Connected Devices & App Versions (Persisted 14-day view + Platform-accurate versions + Force Logout)
        _buildSectionCard(
          title: 'CONNECTED DEVICES & APP VERSIONS (14D)',
          child: devices.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('Devices appear here automatically as operators log in and use the ERP.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                )
              : Column(
                  children: devices.map((d) {
                    final isUpToDate = d['isUpToDate'] == true;
                    final behind = d['buildsBehind'];
                    final statusText = isUpToDate
                        ? 'Up to date'
                        : (behind != null ? '$behind behind' : 'Legacy');
                    final badgeCol = isUpToDate ? const Color(0xFF059669) : const Color(0xFFD97706);

                    final mins = (d['minutesAgo'] as num?)?.toInt() ?? 0;
                    final devStatus = (d['status'] ?? 'INACTIVE').toString();
                    final dotCol = devStatus == 'ONLINE'
                        ? const Color(0xFF10B981)
                        : devStatus == 'TODAY'
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF94A3B8);
                    final seenLabel = mins < 1
                        ? 'Just now'
                        : mins < 60
                            ? '${mins}m ago'
                            : mins < 1440
                                ? '${(mins / 60).floor()}h ago'
                                : '${(mins / 1440).floor()}d ago';
                    final devId = (d['deviceId'] ?? '').toString();
                    final shortDevId = devId.contains('::') ? '' : devId;
                    final uname = (d['username'] ?? '').toString();

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                d['platform'] == 'Android'
                                    ? Icons.phone_android_rounded
                                    : d['platform'] == 'Web'
                                        ? Icons.language_rounded
                                        : Icons.laptop_mac_rounded,
                                size: 20,
                                color: const Color(0xFF475569),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: dotCol,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 1.4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '$uname • ${d['platform']} (${d['branch']})',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                      ),
                                    ),
                                    if (shortDevId.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE2E8F0),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          shortDevId,
                                          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, fontFamily: 'monospace', color: Color(0xFF475569)),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'v${d['version']}${(d['buildNumber'] ?? 0) > 0 ? ' (b${d['buildNumber']})' : ''}  •  $seenLabel',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                            decoration: BoxDecoration(
                              color: badgeCol.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(statusText, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: badgeCol)),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Force Logout $uname',
                            icon: const Icon(Icons.logout_rounded, size: 17, color: Color(0xFFEF4444)),
                            padding: const EdgeInsets.all(6),
                            constraints: const BoxConstraints(),
                            onPressed: () => _confirmRevokeDevice(uname, devId),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TAB 2: BUSINESS INTELLIGENCE
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildBiTab(bool isMobile) {
    final bi = (_data?['bi'] as Map<String, dynamic>?) ?? {};
    final routes = (bi['routeProfitability'] as List?) ?? [];
    final leaks = (bi['rateLeakages'] as List?) ?? [];
    final churn = (bi['silentChurnConsignors'] as List?) ?? [];
    final topConsignors = (bi['topConsignors'] as List?) ?? [];
    final stuckByGd = (bi['stuckByGodown'] as List?) ?? [];

    final maxRouteFreight = routes.fold<double>(
      1,
      (m, r) => (double.tryParse('${r['freight']}') ?? 0) > m ? (double.tryParse('${r['freight']}') ?? 0) : m,
    );

    final kpis = [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF064E3B), Color(0xFF0F766E)]),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('TOTAL FREIGHT REVENUE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFFA7F3D0), letterSpacing: 0.6)),
            const SizedBox(height: 4),
            Text(_fmtMoney(bi['totalFreight']), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white)),
            const SizedBox(height: 4),
            Text(
              'AP: ${_fmtMoney(bi['apFreight'])} • BELL: ${_fmtMoney(bi['bellFreight'])}',
              style: const TextStyle(fontSize: 11, color: Color(0xFFD1FAE5), fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
      _buildStatCard('VOLUME BOOKED', '${bi['totalCases'] ?? 0} Cases', '${bi['gcCount'] ?? 0} GCs • ${bi['gdmCount'] ?? 0} GDMs', const Color(0xFF4F46E5)),
      _buildStatCard('STUCK GODOWN (>3D)', '${bi['stuckGodownCases'] ?? 0} Cases', '${bi['stuckGodownGcs'] ?? 0} GCs awaiting GDM', const Color(0xFFD97706)),
      _buildStatCard('CASHBOOK NET', _fmtMoney(bi['cashNet']), 'In ${_fmtMoney(bi['cashInflow'])} • Out ${_fmtMoney(bi['cashOutflow'])}', const Color(0xFF059669)),
    ];

    return ListView(
      padding: EdgeInsets.all(isMobile ? 12 : 20),
      children: [
        if (isMobile)
          Column(
            children: [
              kpis[0],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: kpis[1]),
                  const SizedBox(width: 8),
                  Expanded(child: kpis[2]),
                ],
              ),
              const SizedBox(height: 8),
              kpis[3],
            ],
          )
        else
          Row(
            children: [
              for (int i = 0; i < kpis.length; i++) ...[
                Expanded(child: kpis[i]),
                if (i < kpis.length - 1) const SizedBox(width: 12),
              ]
            ],
          ),

        const SizedBox(height: 14),

        // Route Profitability
        _buildSectionCard(
          title: 'ROUTE PROFITABILITY (FREIGHT VS LORRY COST)',
          child: routes.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('No dispatched GDMs in this period.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
                )
              : Column(
                  children: routes.map((r) {
                    final freight = (double.tryParse('${r['freight']}') ?? 0);
                    final margin = (double.tryParse('${r['netMargin']}') ?? 0);
                    final pct = (r['marginPct'] ?? 0) as int;
                    final barCol = margin >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${r['route']} (${r['trucks']} trucks • ${r['cases']} cases)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${_fmtMoney(margin)} ($pct%)',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: barCol),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: LinearProgressIndicator(
                              value: (freight / maxRouteFreight).clamp(0.08, 1.0),
                              minHeight: 7,
                              backgroundColor: const Color(0xFFF1F5F9),
                              valueColor: AlwaysStoppedAnimation<Color>(barCol),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),

        const SizedBox(height: 14),

        // Rate Leakages + Silent Churn + Stuck Stock
        if (leaks.isNotEmpty) ...[
          _buildSectionCard(
            title: 'RATE LEAKAGE ALERTS (>25% BELOW CITY AVG)',
            child: Column(
              children: leaks.map((l) => _buildFlagTile(
                    tag: l['city'].toString(),
                    accent: const Color(0xFFD97706),
                    title: 'Avg ₹${l['avgRate']}/case • ${l['lowCount']} low GCs (min ₹${l['lowestRate']})',
                    subtitle: 'Est. gap ${_fmtMoney(l['lostEst'])} • GCs: ${(l['sampleGcs'] as List).join(', ')}',
                  )).toList(),
            ),
          ),
          const SizedBox(height: 14),
        ],

        if (churn.isNotEmpty) ...[
          _buildSectionCard(
            title: 'SILENT CHURN — REGULAR CONSIGNORS (0 BOOKINGS IN 14D)',
            child: Column(
              children: churn.map((c) => _buildFlagTile(
                    tag: '${c['cases']} CASES PRIOR',
                    accent: const Color(0xFFEF4444),
                    title: (c['name'] ?? '').toString(),
                    subtitle: '${c['city']} • ${c['gcs']} GCs in prior 45 days — follow up',
                  )).toList(),
            ),
          ),
          const SizedBox(height: 14),
        ],

        if (stuckByGd.isNotEmpty) ...[
          _buildSectionCard(
            title: 'STUCK GODOWN STOCK (>3 DAYS WITHOUT GDM)',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: stuckByGd.map((s) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Text(
                    'Godown ${s['godown']}: ${s['cases']} cases (${s['gcs']} GCs)',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Top Consignors
        _buildSectionCard(
          title: 'TOP CONSIGNORS (LAST ${_selectedDays}D)',
          child: topConsignors.isEmpty
              ? const Text('No consignor activity in this window.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5))
              : Column(
                  children: topConsignors.map((c) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${c['name']} (${c['gcs']} GCs)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                            ),
                          ),
                          Text(
                            '${c['cases']} cases • ${_fmtMoney(c['freight'])}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5)),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TAB 3: ASK MY ERP (GEMINI COPILOT)
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildAskTab(bool isMobile) {
    return Column(
      children: [
        // Quick Prompt Chips
        Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(isMobile ? 10 : 18, 10, isMobile ? 10 : 18, 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _quickPrompts.map((p) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    label: Text(p, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF4338CA))),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFC7D2FE)),
                    onPressed: _isAsking ? null : () => _sendQuestion(p),
                  ),
                );
              }).toList(),
            ),
          ),
        ),

        // Chat Feed
        Expanded(
          child: ListView.builder(
            controller: _chatScroll,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20, vertical: 8),
            itemCount: _messages.length + (_isAsking ? 1 : 0),
            itemBuilder: (ctx, idx) {
              if (_isAsking && idx == _messages.length) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4F46E5))),
                      SizedBox(width: 10),
                      Text('Querying live ERP data...', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    ],
                  ),
                );
              }
              final msg = _messages[idx];
              final isUser = msg['role'] == 'user';
              return Align(
                alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  constraints: BoxConstraints(maxWidth: isMobile ? 310 : 620),
                  decoration: BoxDecoration(
                    color: isUser ? const Color(0xFF0F172A) : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: isUser ? null : Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: SelectableText(
                    msg['text'] ?? '',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      fontWeight: isUser ? FontWeight.w600 : FontWeight.w500,
                      color: isUser ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        // Input Bar
        Container(
          padding: EdgeInsets.fromLTRB(isMobile ? 10 : 18, 10, isMobile ? 10 : 18, 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _askController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendQuestion(),
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      hintText: 'Ask in English or Tanglish (e.g. AP-5018 status?)...',
                      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.6)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isAsking ? null : () => _sendQuestion(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Ask', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard(String label, String value, String sub, Color accent) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: accent, letterSpacing: 0.5)),
          const SizedBox(height: 4),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
          const SizedBox(height: 2),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildSectionCard({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF334155), letterSpacing: 0.6)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _buildFlagTile({
    required String tag,
    required Color accent,
    required String title,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(5)),
                        child: Text(tag, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: accent)),
                      ),
                      const SizedBox(height: 4),
                      Text(title, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRevokeDevice(String username, String deviceId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFEF4444), size: 22),
            SizedBox(width: 8),
            Text('Force Logout Device?', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          ],
        ),
        content: Text(
          'Revoke all active login sessions for "$username"? They will be signed out on their next action and must enter their PIN again.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Force Logout', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService.revokeDeviceSession(username, deviceId: deviceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Active sessions revoked for $username.'),
            backgroundColor: const Color(0xFF059669),
          ),
        );
        _loadInsights();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to revoke session: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }
}

