import 'package:flutter/material.dart';
import '../services/api_service.dart';

/// Shared City / Station Autocomplete field used across the entire ERP.
/// - Matches both official canonical names (e.g. HUBBALLI, BENGALURU) AND
///   traditional/short aliases (e.g. HUBLI, BANGALORE, BLR, BELGAUM).
/// - Supports `hubsFirst: true` for Transhipment Hub & Delivery At fields.
/// - Offers 1-tap "+ Add <CITY> to Cities" if a brand-new town is typed.
/// - Syncs seamlessly with any external [TextEditingController].
class CityAutocompleteField extends StatefulWidget {
  final TextEditingController controller;
  final String? labelText;
  final String? hintText;
  final InputDecoration? decoration;
  final TextStyle? style;
  final bool hubsFirst;
  final bool isDense;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSelected;
  final TextInputAction? textInputAction;
  final FocusNode? focusNode;

  static bool get hasLoadedCities => _CityAutocompleteFieldState._cachedCities.isNotEmpty;

  /// Returns the canonical City Master name if [raw] matches a city name or alias,
  /// or null if not found in the loaded City Master.
  static String? resolveCanonicalCity(String raw) {
    final q = raw.trim().toUpperCase();
    if (q.isEmpty) return null;
    for (final c in _CityAutocompleteFieldState._cachedCities) {
      final name = (c['name'] ?? '').toString().trim();
      if (name.toUpperCase() == q) return name;
      final aliases = (c['aliases'] ?? '').toString().split(',');
      if (aliases.any((a) => a.trim().toUpperCase() == q)) return name;
    }
    return null;
  }

  const CityAutocompleteField({
    super.key,
    required this.controller,
    this.labelText,
    this.hintText,
    this.decoration,
    this.style,
    this.hubsFirst = false,
    this.isDense = true,
    this.validator,
    this.onChanged,
    this.onSelected,
    this.textInputAction,
    this.focusNode,
  });

  @override
  State<CityAutocompleteField> createState() => _CityAutocompleteFieldState();
}

class _CityAutocompleteFieldState extends State<CityAutocompleteField> {
  static List<Map<String, dynamic>> _cachedCities = [];
  static bool _hasFetched = false;

  late final FocusNode _internalFocusNode;
  FocusNode get _focusNode => widget.focusNode ?? _internalFocusNode;

  @override
  void initState() {
    super.initState();
    _internalFocusNode = FocusNode();
    _ensureLoaded();
  }

  @override
  void dispose() {
    _internalFocusNode.dispose();
    super.dispose();
  }

  Future<void> _ensureLoaded() async {
    if (_hasFetched && _cachedCities.isNotEmpty) return;
    try {
      final list = await ApiService.getCities();
      if (list.isNotEmpty) {
        _cachedCities = list;
        _hasFetched = true;
        if (mounted) setState(() {});
      }
    } catch (_) {
      // Fallback gracefully if offline
    }
  }

  List<Map<String, dynamic>> _filterOptions(String rawQuery) {
    final q = rawQuery.trim().toUpperCase();
    final List<Map<String, dynamic>> base = List.from(_cachedCities);
    if (widget.hubsFirst) {
      base.sort((a, b) {
        final ah = (a['isHub'] == true) ? 0 : 1;
        final bh = (b['isHub'] == true) ? 0 : 1;
        if (ah != bh) return ah.compareTo(bh);
        return (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
      });
    } else {
      base.sort((a, b) => (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
    }

    if (q.isEmpty) {
      return base.take(15).toList();
    }

    final exactPrefix = <Map<String, dynamic>>[];
    final aliasMatch = <Map<String, dynamic>>[];
    final containsMatch = <Map<String, dynamic>>[];

    for (final c in base) {
      final name = (c['name'] ?? '').toString().toUpperCase();
      final aliases = (c['aliases'] ?? '').toString().toUpperCase();
      final state = (c['state'] ?? '').toString().toUpperCase();

      if (name.startsWith(q)) {
        exactPrefix.add(c);
      } else if (aliases.split(',').any((a) => a.trim().startsWith(q))) {
        aliasMatch.add(c);
      } else if (name.contains(q) || aliases.contains(q) || state.contains(q)) {
        containsMatch.add(c);
      }
    }

    final merged = [...exactPrefix, ...aliasMatch, ...containsMatch];
    final hasExact = merged.any((c) => (c['name'] ?? '').toString().toUpperCase() == q);
    if (!hasExact && q.length >= 2) {
      merged.add({
        '__create__': true,
        'name': q,
      });
    }
    return merged.take(12).toList();
  }

  Future<void> _handleOptionSelected(Map<String, dynamic> option) async {
    final name = (option['name'] ?? '').toString().trim().toUpperCase();
    if (name.isEmpty) return;

    if (option['__create__'] == true) {
      try {
        final created = await ApiService.createCity(name, isHub: widget.hubsFirst);
        final canonical = (created['name'] ?? name).toString().trim().toUpperCase();
        if (!_cachedCities.any((c) => (c['name'] ?? '').toString().toUpperCase() == canonical)) {
          _cachedCities = [..._cachedCities, created];
        }
        widget.controller.text = canonical;
        widget.controller.selection = TextSelection.collapsed(offset: canonical.length);
        widget.onChanged?.call(canonical);
        widget.onSelected?.call(canonical);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Added "$canonical" to Cities'),
              duration: const Duration(seconds: 2),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        }
        return;
      } catch (_) {}
    }

    widget.controller.text = name;
    widget.controller.selection = TextSelection.collapsed(offset: name.length);
    widget.onChanged?.call(name);
    widget.onSelected?.call(name);
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final double maxPopupW = (screenW - 40).clamp(220.0, 340.0);

    return RawAutocomplete<Map<String, dynamic>>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      displayStringForOption: (opt) => (opt['name'] ?? '').toString(),
      optionsBuilder: (TextEditingValue val) {
        return _filterOptions(val.text);
      },
      onSelected: _handleOptionSelected,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        final InputDecoration effectiveDecoration = widget.decoration ??
            InputDecoration(
              labelText: widget.labelText,
              hintText: widget.hintText,
              isDense: widget.isDense,
              border: const OutlineInputBorder(),
            );
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          style: widget.style,
          validator: widget.validator,
          textInputAction: widget.textInputAction,
          textCapitalization: TextCapitalization.characters,
          decoration: effectiveDecoration,
          onChanged: (v) => widget.onChanged?.call(v),
          onFieldSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final optList = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(12),
            color: Colors.white,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: 240, maxWidth: maxPopupW),
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: optList.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                itemBuilder: (context, index) {
                  final opt = optList[index];
                  final isCreate = opt['__create__'] == true;
                  final name = (opt['name'] ?? '').toString();
                  final state = (opt['state'] ?? '').toString();
                  final aliases = (opt['aliases'] ?? '').toString();
                  final isHub = opt['isHub'] == true;

                  if (isCreate) {
                    return InkWell(
                      onTap: () => onSelected(opt),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.add_circle_outline_rounded, size: 16, color: Color(0xFF4F46E5)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Add "$name" to Cities',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF4F46E5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return InkWell(
                    onTap: () => onSelected(opt),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    if (isHub) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: const Text(
                                          'HUB',
                                          style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Color(0xFFB45309)),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (state.isNotEmpty || aliases.isNotEmpty)
                                  Text(
                                    [
                                      if (state.isNotEmpty) state,
                                      if (aliases.isNotEmpty) 'aka ${aliases.split(',').take(2).map((e) => e.trim()).join(', ')}',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

