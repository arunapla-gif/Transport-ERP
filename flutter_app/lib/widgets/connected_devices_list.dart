import 'package:flutter/material.dart';
import '../services/api_service.dart';

/// Shared Connected Devices & App Versions list with 1-tap Rename & Force Logout.
/// Reused by both AI Insights & Audit and Admin Controls.
class ConnectedDevicesList extends StatelessWidget {
  final List<dynamic> devices;
  final VoidCallback onChanged;
  final bool isDark;

  const ConnectedDevicesList({
    super.key,
    required this.devices,
    required this.onChanged,
    this.isDark = false,
  });

  @override
  Widget build(BuildContext context) {
    if (devices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          'Devices appear here automatically as operators log in and use the ERP.',
          style: TextStyle(
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            fontSize: 12.5,
          ),
        ),
      );
    }

    return Column(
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
        final nickname = (d['nickname'] ?? '').toString().trim();
        final model = (d['model'] ?? '').toString().trim();
        final os = (d['os'] ?? '').toString().trim();
        final ip = (d['ip'] ?? '').toString().trim();
        final subMeta = [
          if (nickname.isNotEmpty) '$uname (${d['branch']})',
          if (model.isNotEmpty) model,
          if (os.isNotEmpty) os,
          if (ip.isNotEmpty) 'IP $ip',
        ].join(' • ');

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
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
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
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
                        border: Border.all(
                          color: isDark ? const Color(0xFF0F172A) : Colors.white,
                          width: 1.4,
                        ),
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
                            nickname.isNotEmpty
                                ? nickname
                                : '$uname • ${d['platform']} (${d['branch']})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => _confirmRenameDevice(
                            context,
                            devId,
                            nickname.isNotEmpty ? nickname : '$uname (${d['platform']})',
                          ),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(Icons.edit_rounded, size: 13, color: Color(0xFF6366F1)),
                          ),
                        ),
                        if (shortDevId.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              shortDevId,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'monospace',
                                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (subMeta.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        subMeta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      'v${d['version']}${(d['buildNumber'] ?? 0) > 0 ? ' (b${d['buildNumber']})' : ''}  •  $seenLabel',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        fontWeight: FontWeight.w600,
                      ),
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
                child: Text(
                  statusText,
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: badgeCol),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Force Logout $uname',
                icon: const Icon(Icons.logout_rounded, size: 17, color: Color(0xFFEF4444)),
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(),
                onPressed: () => _confirmRevokeDevice(context, uname, devId),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Future<void> _confirmRevokeDevice(BuildContext context, String username, String deviceId) async {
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
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Active sessions revoked for $username.'),
            backgroundColor: const Color(0xFF059669),
          ),
        );
        onChanged();
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to revoke session: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _confirmRenameDevice(BuildContext context, String deviceId, String currentLabel) async {
    final ctrl = TextEditingController(text: currentLabel);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Rename Device', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'e.g. Main Counter PC, Karthik Phone',
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white, elevation: 0),
            child: const Text('Save Name', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (saved == null || saved.isEmpty) return;
    try {
      await ApiService.renameDevice(deviceId, saved);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Device renamed to "$saved".'), backgroundColor: const Color(0xFF059669)),
        );
        onChanged();
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rename failed: $e'), backgroundColor: const Color(0xFFDC2626)),
        );
      }
    }
  }
}

