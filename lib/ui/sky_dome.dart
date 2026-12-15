import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/engine.dart';
import '../painters/sky_painter.dart';
import '../state/sky_view.dart';
import 'theme.dart';

/// The all-sky dome and its zoom: pinch with two fingers, or the + and −
/// buttons in the corner, up to [SkyView.maxZoom] times. Zoomed in, one finger
/// moves the map, and the chip in the other corner goes back to the whole sky.
///
/// At 1× one finger still scrolls the page: the dome fills most of a phone
/// screen and would otherwise strand everything below it. Zoomed in, a finger
/// that lands in the dark corners outside the round lens scrolls the page too.
/// Two fingers on the dome are always a pinch, never a scroll.
class SkyDome extends StatefulWidget {
  final double width;
  final ValueNotifier<SkyView> view;

  /// The map's rotation when it is locked to the compass ([mapRotation]).
  final double rotation;
  final CustomPainter painter;

  /// A tap on the sky: the point it landed on, and the zoom at the time.
  final void Function(({double alt, double az}) at, double zoom) onTapSky;

  const SkyDome({
    super.key,
    required this.width,
    required this.view,
    required this.rotation,
    required this.painter,
    required this.onTapSky,
  });

  @override
  State<SkyDome> createState() => _SkyDomeState();
}

class _SkyDomeState extends State<SkyDome> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(_tick);
  double _animFrom = 1, _animTo = 1;
  ({double alt, double az}) _animAnchor = (alt: 90, az: 0);

  // The touch sequence in progress, followed from the raw pointers so that it
  // is known for certain when the last finger lifts: where it started,
  // whether the dome took it at once (zoomed in, inside the lens), and
  // whether it ever moved or had a second finger. A sequence the dome took
  // that did neither was a tap.
  final Map<int, Offset> _fingers = {};
  bool _grabbed = false, _moved = false, _multi = false, _inside = true;
  Offset _downAt = Offset.zero;
  // The sky point held under the fingers, and the zoom when it was taken.
  // Taken from the raw finger positions whenever a finger lands or lifts:
  // that is the moment the recogniser measures its scale from, while its own
  // start callback only comes with the next move, by which time the fingers
  // have already travelled.
  ({double alt, double az}) _anchor = (alt: 90, az: 0);
  double _z0 = 1;
  Timer? _wheelIdle;

  DomeLens get _lens =>
      DomeLens(widget.width, widget.rotation, widget.view.value);
  Offset get _centre => Offset(widget.width / 2, widget.width / 2);
  ({double alt, double az}) get _centreSky =>
      (alt: widget.view.value.alt, az: widget.view.value.az);

  @override
  void dispose() {
    _wheelIdle?.cancel();
    _anim.dispose();
    super.dispose();
  }

  // ---------------- zooming by steps ----------------

  void _zoomTo(double target, ({double alt, double az}) anchor) {
    _anim.stop();
    _animFrom = widget.view.value.z;
    _animTo = clampD(target, 1, SkyView.maxZoom);
    _animAnchor = anchor;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _anim.value = 1; // jumps straight there through _tick
    } else {
      _anim.forward(from: 0);
    }
  }

  void _tick() {
    final t = Curves.easeOutCubic.transform(_anim.value);
    final z = _animFrom * math.pow(_animTo / _animFrom, t).toDouble();
    widget.view.value = _lens.pin(_animAnchor, _centre, z);
  }

  void _zoomBy(double f) => _zoomTo(widget.view.value.z * f, _centreSky);
  void _whole() => _zoomTo(1, _centreSky);

  /// A pinch let go just short of 1× goes the rest of the way.
  void _settle() {
    final z = widget.view.value.z;
    if (z > 1.001 && z < 1.08) _whole();
  }

  // ---------------- fingers ----------------

  bool _grab(Offset p) {
    final lens = _lens;
    return lens.zoomed && lens.contains(p, 4);
  }

  void _hold() {
    var sum = Offset.zero;
    for (final p in _fingers.values) {
      sum += p;
    }
    _anchor = _lens.from(sum / _fingers.length.toDouble());
    _z0 = widget.view.value.z;
  }

  void _onDown(PointerDownEvent e) {
    _anim.stop();
    if (_fingers.isEmpty) {
      _moved = false;
      _multi = false;
      _downAt = e.localPosition;
      _grabbed = _grab(e.localPosition);
      final lens = _lens;
      _inside = !lens.zoomed || lens.contains(e.localPosition, 4);
    }
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length > 1) _multi = true;
    _hold();
  }

  void _onMove(PointerMoveEvent e) {
    if (_fingers.containsKey(e.pointer)) _fingers[e.pointer] = e.localPosition;
    if ((e.localPosition - _downAt).distance > 8) _moved = true;
  }

  void _onUp(PointerEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    if (_fingers.isNotEmpty) {
      _hold(); // carry on with the fingers that are left
      return;
    }
    if (_grabbed && !_moved && !_multi) {
      // The dome took this touch from the start, so the tap recogniser lost
      // it: the tap is ours to report.
      _tapAt(_downAt);
    } else if (_multi) {
      _settle();
    }
  }

  void _onStart(ScaleStartDetails d) => _anim.stop();

  void _onUpdate(ScaleUpdateDetails d) {
    final v = widget.view.value;
    // One finger moves the map only when zoomed in, from inside the lens.
    if (d.pointerCount < 2 && (!v.zoomed || !_inside)) return;
    widget.view.value = _lens.pin(_anchor, d.localFocalPoint, _z0 * d.scale);
  }

  void _tapAt(Offset p) {
    final lens = _lens;
    if (lens.zoomed && !lens.contains(p, 4)) return;
    widget.onTapSky(lens.from(p), lens.z);
  }

  /// A trackpad pinch, or Ctrl/⌘ with a mouse wheel, zooms at the pointer; a
  /// plain wheel is left to scroll the page.
  void _onSignal(PointerSignalEvent e) {
    double? f;
    if (e is PointerScaleEvent) {
      f = e.scale;
    } else if (e is PointerScrollEvent &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      f = math.exp(clampD(-e.scrollDelta.dy * 0.01, -0.3, 0.3));
    }
    if (f == null) return;
    final factor = f;
    GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
      _anim.stop();
      final lens = _lens;
      final p = ev.localPosition;
      widget.view.value = lens.pin(lens.from(p), p, widget.view.value.z * factor);
      _wheelIdle?.cancel();
      _wheelIdle = Timer(const Duration(milliseconds: 250), _settle);
    });
  }

  // ---------------- layout ----------------

  @override
  Widget build(BuildContext context) {
    final c = SkyColors.of(context);
    final w = widget.width;
    final compact = compactPhone(context);
    return SizedBox(
      width: w,
      height: w,
      child: Stack(
        children: [
          Positioned.fill(
            child: Listener(
              onPointerDown: _onDown,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onUp,
              onPointerSignal: _onSignal,
              child: RawGestureDetector(
                gestures: <Type, GestureRecognizerFactory>{
                  _DomeScale: GestureRecognizerFactoryWithHandlers<_DomeScale>(
                    () => _DomeScale(grab: _grab, debugOwner: this),
                    (r) {
                      r
                        ..onStart = _onStart
                        ..onUpdate = _onUpdate;
                    },
                  ),
                  TapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(debugOwner: this),
                    (r) => r.onTapUp = (d) => _tapAt(d.localPosition),
                  ),
                },
                child: CustomPaint(painter: widget.painter, size: Size(w, w)),
              ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<SkyView>(
              valueListenable: widget.view,
              builder: (context, v, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _button(c, Icons.add, 'ซูมเข้า',
                      v.atMax ? null : () => _zoomBy(1.6)),
                  const SizedBox(height: 6),
                  _button(c, Icons.remove, 'ซูมออก',
                      v.zoomed ? () => _zoomBy(1 / 1.6) : null),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            bottom: 4,
            child: ValueListenableBuilder<SkyView>(
              valueListenable: widget.view,
              builder: (context, v, _) =>
                  v.zoomed ? _wholeChip(c, v, compact) : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(Sky c, IconData icon, String label, VoidCallback? onTap) {
    final on = onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: c.panel.withOpacity(0.85),
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 18,
                  spreadRadius: -8,
                  offset: Offset(0, 6)),
            ],
          ),
          child: Icon(icon,
              size: 20, color: on ? c.fg : c.muted.withOpacity(0.45)),
        ),
      ),
    );
  }

  Widget _wholeChip(Sky c, SkyView v, bool compact) {
    final level = '×${v.z.toStringAsFixed(1)}';
    return Semantics(
      button: true,
      label: 'ซูม $level แตะเพื่อกลับไปดูทั้งฟ้า',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _whole,
        child: Container(
          height: 30,
          padding: const EdgeInsets.fromLTRB(8, 0, 10, 0),
          decoration: BoxDecoration(
            color: c.panel.withOpacity(0.85),
            border: Border.all(color: c.amber.withOpacity(0.4)),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.zoom_out, size: 15, color: c.amber),
              const SizedBox(width: 4),
              Text(level,
                  style: TextStyle(fontFamily: fMono, fontSize: 12, color: c.amber)),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text('ดูทั้งฟ้า', style: TextStyle(fontSize: 12, color: c.amber)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A scale recogniser that wins the dome's touches before the page's scroll
/// can: at once for a second finger (a pinch is never a scroll), and for the
/// first finger too when [grab] says so (zoomed in, inside the lens).
class _DomeScale extends ScaleGestureRecognizer {
  _DomeScale({required this.grab, super.debugOwner});

  final bool Function(Offset local) grab;
  final Set<int> _down = {};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _down.add(event.pointer);
    if (_down.length >= 2 || grab(event.localPosition)) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void stopTrackingPointer(int pointer) {
    _down.remove(pointer);
    super.stopTrackingPointer(pointer);
  }
}
