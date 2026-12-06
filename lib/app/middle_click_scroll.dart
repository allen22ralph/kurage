import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Browser-style scrolling with the middle mouse button, on every page.
///
/// A middle click drops a marker; moving the mouse away from it scrolls
/// what's under it that way, faster the further away. Any click, the wheel
/// or Esc stops it (that click isn't passed on). Held and dragged instead,
/// it scrolls while held and stops on release. What scrolls is whatever
/// is under the marker: up and down, and sideways (a row inside a page
/// that scrolls down goes both ways).
class MiddleClickScroll extends StatefulWidget {
  const MiddleClickScroll({super.key, required this.child});

  final Widget child;

  /// Distance from the marker that doesn't scroll yet.
  static const deadZone = 14.0;

  /// Scroll speed (pixels a second) at [distance] from the marker.
  static double speedAt(double distance) {
    final past = distance.abs() - deadZone;
    if (past <= 0) return 0;
    return (math.pow(past, 1.15) * 5).clamp(0, 6000).toDouble() * distance.sign;
  }

  @override
  State<MiddleClickScroll> createState() => _MiddleClickScrollState();
}

class _MiddleClickScrollState extends State<MiddleClickScroll> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);

  /// Where the middle button went down (the marker), while scrolling.
  Offset? _anchor;
  Offset _pointer = Offset.zero;
  ScrollPosition? _vertical;
  ScrollPosition? _horizontal;

  /// Held and dragged: stops on release. A click: stays on until the next.
  bool _sticky = false;
  DateTime _downAt = DateTime(0);
  Duration _last = Duration.zero;

  bool get _active => _anchor != null;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _start(PointerDownEvent e) {
    final (vertical, horizontal) = _scrollablesAt(e.position, e.viewId);
    if (vertical == null && horizontal == null) return;
    setState(() {
      _anchor = e.position;
      _pointer = e.position;
      _vertical = vertical;
      _horizontal = horizontal;
      _sticky = false;
    });
    _downAt = DateTime.now();
    _last = Duration.zero;
    _ticker.start();
    HardwareKeyboard.instance.addHandler(_key);
  }

  void _stop() {
    if (!_active) return;
    _ticker.stop();
    HardwareKeyboard.instance.removeHandler(_key);
    setState(() {
      _anchor = null;
      _vertical = null;
      _horizontal = null;
      _sticky = false;
    });
  }

  bool _key(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _stop();
      return true;
    }
    return false;
  }

  void _tick(Duration elapsed) {
    final anchor = _anchor;
    if (anchor == null) return;
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (dt <= 0) return;
    // A row scrolled out of the page is gone (built again later): let go.
    if (_gone(_vertical)) _vertical = null;
    if (_gone(_horizontal)) _horizontal = null;
    if (_vertical == null && _horizontal == null) return _stop();
    final d = _pointer - anchor;
    _move(_vertical, MiddleClickScroll.speedAt(d.dy) * dt);
    _move(_horizontal, MiddleClickScroll.speedAt(d.dx) * dt);
  }

  static bool _gone(ScrollPosition? p) => p != null && p.context is State && !(p.context as State).mounted;

  static void _move(ScrollPosition? p, double by) {
    if (p == null || by == 0 || !p.hasContentDimensions) return;
    final to = (p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (to != p.pixels) p.jumpTo(to);
  }

  /// The innermost scrollable each way under [at] that has room to scroll.
  (ScrollPosition?, ScrollPosition?) _scrollablesAt(Offset at, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, at, viewId);
    ScrollPosition? vertical, horizontal;
    for (final entry in result.path) {
      final hit = entry.target;
      // In a gap between widgets (by a row's title, say) the list itself
      // isn't hit, only what wraps it: the list just below that counts.
      final target = hit is RenderObject ? _viewportAtOrBelow(hit) : null;
      if (target == null) continue;
      final (offset, direction) = _viewportOf(target);
      if (offset is! ScrollPosition || direction == null) continue;
      if (!offset.hasContentDimensions || offset.maxScrollExtent <= offset.minScrollExtent) continue;
      if (axisDirectionToAxis(direction) == Axis.vertical) {
        vertical ??= offset;
      } else {
        horizontal ??= offset;
      }
      if (vertical != null && horizontal != null) break;
    }
    return (vertical, horizontal);
  }

  /// [o] if it's a viewport, else the first one down a single line of
  /// children below it (what a scrollable wraps its list in), else null.
  static RenderAbstractViewport? _viewportAtOrBelow(RenderObject o) {
    RenderObject? at = o;
    for (var depth = 0; at != null && depth < 16; depth++) {
      if (at is RenderAbstractViewport) return at;
      RenderObject? only;
      var count = 0;
      at.visitChildren((child) {
        count++;
        only = child;
      });
      at = count == 1 ? only : null;
    }
    return null;
  }

  /// A viewport's scroll offset and direction: lists and grids
  /// ([RenderViewportBase]), and a single scrolling child (whose render
  /// object isn't public, but has the same two).
  static (ViewportOffset?, AxisDirection?) _viewportOf(RenderAbstractViewport v) {
    if (v is RenderViewportBase) return (v.offset, v.axisDirection);
    try {
      final dynamic any = v;
      return (any.offset as ViewportOffset?, any.axisDirection as AxisDirection?);
    } on Object {
      return (null, null);
    }
  }

  void _down(PointerDownEvent e) {
    if (_active) {
      // Any click while scrolling stops it (the layer above keeps it from
      // reaching what's under it).
      if (_sticky) _stop();
      return;
    }
    if (e.kind == PointerDeviceKind.mouse && e.buttons & kMiddleMouseButton != 0) _start(e);
  }

  void _up(PointerUpEvent e) {
    final anchor = _anchor;
    if (anchor == null || _sticky) return;
    // A quick click with little movement: stays on until the next click.
    final quick = DateTime.now().difference(_downAt) < const Duration(milliseconds: 350);
    if (quick && (e.position - anchor).distance < MiddleClickScroll.deadZone) {
      setState(() => _sticky = true);
    } else {
      _stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final anchor = _anchor;
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerMove: (e) => _pointer = e.position,
      onPointerHover: (e) => _pointer = e.position,
      onPointerSignal: (_) => _sticky ? _stop() : null,
      child: MouseRegion(
        cursor: _active ? SystemMouseCursors.allScroll : MouseCursor.defer,
        child: Stack(
          children: [
            widget.child,
            if (anchor != null) ...[
              // While on: clicks stop it here instead of reaching the page.
              if (_sticky) Positioned.fill(child: Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) {})),
              Positioned(
                left: anchor.dx - 18,
                top: anchor.dy - 18,
                child: IgnorePointer(
                  child: _Marker(vertical: _vertical != null, horizontal: _horizontal != null),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The marker where scrolling started: arrows for the ways it can go.
class _Marker extends StatelessWidget {
  const _Marker({required this.vertical, required this.horizontal});

  final bool vertical;
  final bool horizontal;

  @override
  Widget build(BuildContext context) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xCC101114),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white70),
        ),
        child: RotatedBox(
          // Sideways only: the up-and-down arrows, turned.
          quarterTurns: horizontal && !vertical ? 1 : 0,
          child: Icon(vertical && horizontal ? Icons.open_with : Icons.unfold_more, size: 20, color: Colors.white),
        ),
      );
}
