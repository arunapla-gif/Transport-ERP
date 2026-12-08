import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Smoothly enhances wired mouse-wheel scrolling on Desktop & Web without
/// interfering with native touchpad 2-finger scrolling.
///
/// - Touchpad emits rapid (< 28ms) continuous events or diagonal (dx != 0) events:
///   those pass straight through natively so trackpad stays 100% silky.
/// - Physical mouse wheels emit discrete mechanical notches: this applies a
///   comfortable [mouseMultiplier] boost and a short ease-out animation so
///   vertical scrolling feels effortless instead of stiff/steppy.
/// - Holding `Shift` while scrolling is ignored here so an inner
///   [DesktopTableScroll] can use `Shift + Wheel` for horizontal scrolling.
class SmoothMouseScroll extends StatefulWidget {
  final ScrollController controller;
  final Widget child;
  final double mouseMultiplier;

  const SmoothMouseScroll({
    super.key,
    required this.controller,
    required this.child,
    this.mouseMultiplier = 1.8,
  });

  @override
  State<SmoothMouseScroll> createState() => _SmoothMouseScrollState();
}

class _SmoothMouseScrollState extends State<SmoothMouseScroll> {
  double? _targetOffset;
  int _lastEventMs = 0;

  bool get _isShiftPressed {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight) ||
        keys.contains(LogicalKeyboardKey.shift);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!widget.controller.hasClients) return;

    // Let Shift + Wheel pass through to any inner horizontal table scroller
    if (_isShiftPressed) return;

    final dy = event.scrollDelta.dy;
    final dx = event.scrollDelta.dx;
    if (dy == 0) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedMs = nowMs - _lastEventMs;
    _lastEventMs = nowMs;

    // Heuristic: Trackpad sends rapid continuous events (< 26ms apart) or
    // diagonal events (dx != 0). Let native Flutter handle trackpad directly.
    final bool looksLikeTrackpad = dx != 0 || (elapsedMs < 26 && dy.abs() < 36);
    if (looksLikeTrackpad) {
      _targetOffset = null;
      return;
    }

    final pos = widget.controller.position;
    if (pos.maxScrollExtent <= pos.minScrollExtent) return;

    // Claim this mouse-wheel notch so the inner Scrollable doesn't double-scroll
    GestureBinding.instance.pointerSignalResolver.register(event, (PointerSignalEvent resolvedEvent) {
      if (!mounted || !widget.controller.hasClients) return;
      final currentPos = widget.controller.position;
      // If an animation is already in flight and we're scrolling the same direction,
      // accumulate onto the target so rapid wheel flicks feel responsive.
      final double base = (_targetOffset != null && elapsedMs < 220)
          ? _targetOffset!
          : currentPos.pixels;

      // Normalize tiny macOS USB mouse notches (~10-30px) while keeping Windows notches (~100px) smooth
      final double boostedDelta = dy.abs() < 45 ? dy * (widget.mouseMultiplier + 0.6) : dy * widget.mouseMultiplier;
      final double next = (base + boostedDelta).clamp(
        currentPos.minScrollExtent,
        currentPos.maxScrollExtent,
      );
      _targetOffset = next;

      widget.controller.animateTo(
        next,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: widget.child,
    );
  }
}

/// Desktop-friendly horizontal table container:
/// - Expands to fill the full available viewport width on wide monitors
///   (eliminating unnecessary horizontal scrollbars when the table fits).
/// - When the viewport is narrower than [minWidth], shows an always-visible,
///   grabbable bottom scrollbar AND supports `Shift + Mouse Wheel` to scroll
///   horizontally smoothly.
class DesktopTableScroll extends StatefulWidget {
  final double minWidth;
  final Widget child;

  const DesktopTableScroll({
    super.key,
    required this.minWidth,
    required this.child,
  });

  @override
  State<DesktopTableScroll> createState() => _DesktopTableScrollState();
}

class _DesktopTableScrollState extends State<DesktopTableScroll> {
  final ScrollController _hController = ScrollController();

  @override
  void dispose() {
    _hController.dispose();
    super.dispose();
  }

  bool get _isShiftPressed {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight) ||
        keys.contains(LogicalKeyboardKey.shift);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_hController.hasClients) return;
    if (!_isShiftPressed) return;

    final pos = _hController.position;
    if (pos.maxScrollExtent <= pos.minScrollExtent) return;

    final delta = event.scrollDelta.dy != 0 ? event.scrollDelta.dy : event.scrollDelta.dx;
    if (delta == 0) return;

    GestureBinding.instance.pointerSignalResolver.register(event, (PointerSignalEvent resolvedEvent) {
      if (!mounted || !_hController.hasClients) return;
      final currentPos = _hController.position;
      final target = (currentPos.pixels + delta * 1.5).clamp(
        currentPos.minScrollExtent,
        currentPos.maxScrollExtent,
      );
      _hController.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.maxWidth > widget.minWidth
            ? constraints.maxWidth
            : widget.minWidth;
        final needsHorizontalScroll = widget.minWidth > constraints.maxWidth + 1;

        return Listener(
          onPointerSignal: _handlePointerSignal,
          child: Scrollbar(
            controller: _hController,
            thumbVisibility: needsHorizontalScroll,
            interactive: true,
            child: SingleChildScrollView(
              controller: _hController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: effectiveWidth,
                child: widget.child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Drop-in replacement for [SingleChildScrollView] that automatically manages
/// its own [ScrollController] and wraps it in [SmoothMouseScroll] + [Scrollbar]
/// so Windows/macOS mouse-wheel scrolling feels smooth on every screen.
class AutoSmoothScroll extends StatefulWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;

  const AutoSmoothScroll({
    super.key,
    required this.child,
    this.padding,
  });

  @override
  State<AutoSmoothScroll> createState() => _AutoSmoothScrollState();
}

class _AutoSmoothScrollState extends State<AutoSmoothScroll> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SmoothMouseScroll(
      controller: _controller,
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        interactive: true,
        child: SingleChildScrollView(
          controller: _controller,
          padding: widget.padding,
          child: widget.child,
        ),
      ),
    );
  }
}

