import 'package:flutter/material.dart';
import '../models/lorry_supplier.dart';
import '../services/api_service.dart';
import '../widgets/desktop_scroll_widgets.dart';

class LorrySupplierMasterScreen extends StatefulWidget {
  const LorrySupplierMasterScreen({super.key});

  @override
  State<LorrySupplierMasterScreen> createState() => _LorrySupplierMasterScreenState();
}

class _LorrySupplierMasterScreenState extends State<LorrySupplierMasterScreen> {
  List<LorrySupplier> _suppliers = [];
  bool _isLoading = false;
  bool _isSaving = false;
  int? _editingId;

  final _searchCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _phone2Ctrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadSuppliers();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _nameCtrl.dispose();
    _cityCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _notesCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSuppliers() async {
    setState(() => _isLoading = true);
    try {
      final list = await ApiService.getLorrySuppliers();
      if (mounted) setState(() => _suppliers = list);
    } catch (e) {
      _toast('Failed to load suppliers: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          backgroundColor: isError ? const Color(0xFFE11D48) : const Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
          width: 420,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
  }

  void _clearForm() {
    setState(() {
      _editingId = null;
      _nameCtrl.clear();
      _cityCtrl.clear();
      _phoneCtrl.clear();
      _phone2Ctrl.clear();
      _notesCtrl.clear();
    });
  }

  void _startEdit(LorrySupplier s) {
    setState(() {
      _editingId = s.id;
      _nameCtrl.text = s.name;
      _cityCtrl.text = s.city ?? '';
      _phoneCtrl.text = s.phone ?? '';
      _phone2Ctrl.text = s.phone2 ?? '';
      _notesCtrl.text = s.notes ?? '';
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  Future<void> _handleSave() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _toast('Lorry Supplier Name is required', isError: true);
      return;
    }
    setState(() => _isSaving = true);
    try {
      await ApiService.saveLorrySupplier(
        {
          'name': name,
          'city': _cityCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'phone2': _phone2Ctrl.text.trim(),
          'notes': _notesCtrl.text.trim(),
        },
        id: _editingId,
      );
      if (!mounted) return;
      _toast(_editingId != null ? 'Lorry Supplier updated' : 'Lorry Supplier added');
      _clearForm();
      await _loadSuppliers();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _handleDelete(LorrySupplier s) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Lorry Supplier?'),
        content: Text('Delete "${s.name}" from Lorry Supplier Master? Existing GDMs will keep their saved supplier name.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService.deleteLorrySupplier(s.id);
      if (!mounted) return;
      _toast('Deleted "${s.name}"');
      if (_editingId == s.id) _clearForm();
      await _loadSuppliers();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  List<LorrySupplier> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _suppliers;
    return _suppliers.where((s) =>
        s.name.toLowerCase().contains(q) ||
        (s.city?.toLowerCase().contains(q) ?? false) ||
        (s.phone?.toLowerCase().contains(q) ?? false) ||
        (s.phone2?.toLowerCase().contains(q) ?? false)).toList();
  }

  Widget _field(String label, TextEditingController ctrl, {String? hint, TextInputType? kb}) {
    return TextField(
      controller: ctrl,
      keyboardType: kb,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF059669), width: 1.5)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _filtered;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: AutoSmoothScroll(
        child: SingleChildScrollView(
          controller: _scrollCtrl,
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: const Icon(Icons.handshake_rounded, color: Color(0xFF059669), size: 22),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Lorry Supplier Master', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                            Text('Manage lorry suppliers / brokers for GDM Transport Through selection', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                          ],
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _isLoading ? null : _loadSuppliers,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Form Card
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _editingId != null ? 'Edit Lorry Supplier' : 'Add New Lorry Supplier',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                            if (_editingId != null)
                              TextButton.icon(
                                onPressed: _clearForm,
                                icon: const Icon(Icons.close_rounded, size: 15),
                                label: const Text('Cancel Edit'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        LayoutBuilder(
                          builder: (_, c) {
                            final wide = c.maxWidth >= 700;
                            if (wide) {
                              return Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(flex: 2, child: _field('Supplier / Broker Name *', _nameCtrl, hint: 'e.g. Sri Murugan Lorry Suppliers')),
                                      const SizedBox(width: 12),
                                      Expanded(flex: 2, child: _field('City / Place', _cityCtrl, hint: 'e.g. Sivakasi, Namakkal')),
                                      const SizedBox(width: 12),
                                      Expanded(child: _field('Phone 1', _phoneCtrl, kb: TextInputType.phone)),
                                      const SizedBox(width: 12),
                                      Expanded(child: _field('Phone 2', _phone2Ctrl, kb: TextInputType.phone)),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(child: _field('Notes (Optional)', _notesCtrl, hint: 'Commission terms, regular routes, etc.')),
                                      const SizedBox(width: 12),
                                      ElevatedButton.icon(
                                        onPressed: _isSaving ? null : _handleSave,
                                        icon: _isSaving
                                            ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                            : const Icon(Icons.save_rounded, size: 17),
                                        label: Text(_editingId != null ? 'Update Supplier' : 'Save Supplier'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF059669),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _field('Supplier / Broker Name *', _nameCtrl),
                                const SizedBox(height: 10),
                                _field('City / Place', _cityCtrl),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(child: _field('Phone 1', _phoneCtrl, kb: TextInputType.phone)),
                                    const SizedBox(width: 10),
                                    Expanded(child: _field('Phone 2', _phone2Ctrl, kb: TextInputType.phone)),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                _field('Notes (Optional)', _notesCtrl),
                                const SizedBox(height: 12),
                                ElevatedButton.icon(
                                  onPressed: _isSaving ? null : _handleSave,
                                  icon: const Icon(Icons.save_rounded, size: 17),
                                  label: Text(_editingId != null ? 'Update Supplier' : 'Save Supplier'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF059669),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 13),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // List Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text('Saved Lorry Suppliers (${list.length})', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                            const Spacer(),
                            SizedBox(
                              width: 260,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (_) => setState(() {}),
                                style: const TextStyle(fontSize: 12.5),
                                decoration: InputDecoration(
                                  hintText: 'Search supplier, city or phone...',
                                  prefixIcon: const Icon(Icons.search_rounded, size: 17),
                                  isDense: true,
                                  filled: true,
                                  fillColor: const Color(0xFFF8FAFC),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_isLoading)
                          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                        else if (list.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(28),
                            child: Center(
                              child: Text('No lorry suppliers found. Add your first lorry supplier above.', style: TextStyle(color: Color(0xFF64748B))),
                            ),
                          )
                        else
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: list.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (_, i) {
                              final s = list[i];
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                leading: CircleAvatar(
                                  radius: 17,
                                  backgroundColor: const Color(0xFFECFDF5),
                                  child: Text(
                                    s.name.isNotEmpty ? s.name[0].toUpperCase() : 'S',
                                    style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF059669)),
                                  ),
                                ),
                                title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF0F172A))),
                                subtitle: Text(
                                  [
                                    if (s.city?.trim().isNotEmpty == true) s.city!.trim(),
                                    if (s.phone?.trim().isNotEmpty == true) 'Ph: ${s.phone!.trim()}',
                                    if (s.phone2?.trim().isNotEmpty == true) 'Ph2: ${s.phone2!.trim()}',
                                    if (s.notes?.trim().isNotEmpty == true) s.notes!.trim(),
                                  ].join('  •  '),
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Edit',
                                      icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF4F46E5)),
                                      onPressed: () => _startEdit(s),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete',
                                      icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFE11D48)),
                                      onPressed: () => _handleDelete(s),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
