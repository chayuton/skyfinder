import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../engine/engine.dart';
import '../engine/sky.dart';
import '../data/stars.dart';
import '../state/app_state.dart';
import '../state/sky_view.dart';
import '../ui/theme.dart';

/// Shared helpers -----------------------------------------------------------

List<double> vec3(double alt, double az) => [
      math.cos(alt * d2r) * math.cos(az * d2r),
      math.cos(alt * d2r) * math.sin(az * d2r),
      math.sin(alt * d2r),
    ];

double dot3(List<double> a, List<double> b) =>
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

/// With the map locked to the compass, the direction the observer faces sits at
/// the bottom of the dome, so the top of the dome is that heading plus 180.
/// The heading is the compass bearing of the phone's top edge, which stays
/// steady with the phone flat in the hand; the camera bearing used before
/// spun at random there, because the camera then points at the ground.
double mapRotation(AppState s) {
  final h = s.deviceHeading;
  return (s.faceLock && s.sensorOn && h != null) ? h - 180 : 0;
}

/// The dome is drawn looking UP: the zenith is the centre, the horizon the rim,
/// and east falls on the LEFT, the way an all-sky chart held overhead reads.
Offset domeProject(
    double alt, double az, double radius, Offset c, double rot) {
  final r = radius * (90 - alt) / 90;
  final a = (az - rot) * d2r;
  return Offset(c.dx - r * math.sin(a), c.dy - r * math.cos(a));
}

({double alt, double az}) domeUnproject(
    Offset p, double radius, Offset c, double rot) {
  final dx = c.dx - p.dx, dy = c.dy - p.dy;
  final r = math.sqrt(dx * dx + dy * dy);
  return (
    alt: 90 - (r / radius) * 90,
    az: norm360(math.atan2(dx, dy) * r2d + rot)
  );
}

void drawPhase(Canvas canvas, Offset c, double r, double k, double limbAngle,
    Color lit, Color dark) {
  k = clampD(k, 0, 1);
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(limbAngle - math.pi / 2);
  final rect = Rect.fromCircle(center: Offset.zero, radius: r);
  canvas.drawCircle(Offset.zero, r, Paint()..color = dark);
  canvas.drawArc(rect, -math.pi / 2, math.pi, true, Paint()..color = lit);
  final a = r * (1 - 2 * k).abs();
  canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 2 * math.max(a, 0.01),
          height: 2 * r),
      Paint()..color = k < 0.5 ? dark : lit);
  canvas.restore();
}

TextPainter _label(String text, Color color, double size,
    {FontWeight weight = FontWeight.w600, String family = fBody}) {
  final tp = TextPainter(
    text: TextSpan(
        text: text,
        style: TextStyle(
            color: color, fontSize: size, fontWeight: weight, fontFamily: family)),
    textDirection: TextDirection.ltr,
  )..layout();
  return tp;
}

/// The dome as a lens onto the all-sky chart. At 1× it is the chart itself;
/// zoomed in, the chart is magnified [z] times about the view's centre point,
/// which sits at the middle of the dome.
class DomeLens {
  final double radius, rot, z;
  final Offset centre;
  final Offset _f; // the view's centre point on the unzoomed chart

  DomeLens(double width, this.rot, SkyView v)
      : radius = width / 2 - 22,
        centre = Offset(width / 2, width / 2),
        z = v.z,
        _f = domeProject(
            v.alt, v.az, width / 2 - 22, Offset(width / 2, width / 2), rot);

  bool get zoomed => z > 1.001;

  /// The zenith and the horizon circle on screen.
  Offset get zenith => centre + (centre - _f) * z;
  double get horizonRadius => radius * z;

  bool contains(Offset p, [double pad = 0]) =>
      (p - centre).distance <= radius + pad;

  Offset to(double alt, double az) =>
      centre + (domeProject(alt, az, radius, centre, rot) - _f) * z;

  ({double alt, double az}) from(Offset p) =>
      domeUnproject(_f + (p - centre) / z, radius, centre, rot);

  /// The view, at [zoom], that holds sky point [a] under screen point [p].
  SkyView pin(({double alt, double az}) a, Offset p, double zoom) {
    final zz = clampD(zoom, 1, SkyView.maxZoom);
    final b = domeProject(a.alt, a.az, radius, centre, rot);
    final f = domeUnproject(b - (p - centre) / zz, radius, centre, rot);
    return SkyView(zz, f.alt, f.az);
  }
}

/// All-sky dome ------------------------------------------------------------

class SkyDomePainter extends CustomPainter {
  final Scene sc;
  final AppState s;
  final Sky c;

  /// AppState is mutated in place, so the old painter and the new one hold the
  /// same object and comparing their fields always says "unchanged". The state
  /// that matters is flattened into a string at construction time instead;
  /// without it, tapping a layer toggle does nothing until the clock ticks.
  /// The zoom is not in it: the painter listens to [AppState.skyView] itself,
  /// so a pinch repaints the dome without rebuilding anything else.
  final String sig;

  SkyDomePainter(this.sc, this.s, this.c)
      : sig = '${sc.jd}|${s.lat}|${s.lon}|${s.height}|${s.magLim}|${s.lines}'
            '|${s.names}|${s.milky}|${s.ecliptic}'
            '|${mapRotation(s).toStringAsFixed(1)}'
            '|${s.selected?.kind}${s.selected?.id}|${s.nightMode}',
        super(repaint: s.skyView);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final lens = DomeLens(w, mapRotation(s), s.skyView.value);
    final centre = lens.centre;
    final radius = lens.radius;
    final z = lens.z;
    final zoomed = lens.zoomed;
    final zenith = lens.zenith;
    final hr = lens.horizonRadius;
    final dk = darkness(sc.sunAlt);
    // Points of light grow a little as you zoom; areas (the Milky Way) in full.
    final grow = math.pow(z, 0.38).toDouble();
    final growB = math.pow(z, 0.3).toDouble();
    bool inLens(Offset o, double pad) => !zoomed || lens.contains(o, pad);

    // Ground colour tracks how far the Sun has sunk.
    final List<Color> grad = s.nightMode
        ? [const Color(0xFF240708), const Color(0xFF140304)]
        : dk > 0.75
            ? [const Color(0xFF0B1226), const Color(0xFF060A16)]
            : dk > 0.35
                ? [const Color(0xFF152340), const Color(0xFF0C1430)]
                : dk > 0.08
                    ? [const Color(0xFF2A2F55), const Color(0xFF1A1E3E)]
                    : [const Color(0xFF2E4F82), const Color(0xFF1D355C)];
    canvas.save();
    canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: centre, radius: radius + 1)));
    if (zoomed) {
      // below the horizon, where the view has slid out past it
      canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..color = s.nightMode
                ? const Color(0xFF0E0304)
                : const Color(0xFF04060D));
    }
    canvas.drawCircle(
        zenith,
        hr,
        Paint()..shader = ui.Gradient.radial(zenith, hr, grad, [0.0, 1.0]));

    canvas.save();
    canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: centre, radius: radius)));
    if (zoomed) {
      canvas.clipPath(
          Path()..addOval(Rect.fromCircle(center: zenith, radius: hr)));
    }

    if (s.milky && dk > 0.3) {
      final p = Paint()..blendMode = BlendMode.plus;
      final br = radius * 0.115 * z;
      for (final m in milkyWay) {
        final aa = eqToAltAz(m.ra, m.dec, s.lat, s.lon, sc.jd);
        if (aa.alt < 0) continue;
        final o = lens.to(aa.alt, aa.az);
        if (!inLens(o, br * 1.3)) continue;
        final a = m.w * 0.058 * dk * clampD(aa.alt / 20, 0.25, 1);
        if (zoomed) {
          // Magnified, flat discs show their edges as stripes: feather them,
          // keeping the same total light.
          canvas.drawCircle(
              o,
              br * 1.3,
              Paint()
                ..blendMode = BlendMode.plus
                ..shader = ui.Gradient.radial(o, br * 1.3, [
                  c.milky.withOpacity((a * 1.3).clamp(0.0, 1.0)),
                  c.milky.withOpacity((a * 0.85).clamp(0.0, 1.0)),
                  c.milky.withOpacity(0),
                ], [
                  0.0, 0.6, 1.0
                ]));
          continue;
        }
        p.color = c.milky.withOpacity(a.clamp(0.0, 1.0));
        canvas.drawCircle(o, br, p);
      }
    }

    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = s.nightMode ? const Color(0xFF4A1414) : const Color(0xFF22304E);
    for (final a in [30.0, 60.0]) {
      canvas.drawCircle(zenith, hr * (90 - a) / 90, grid);
    }
    for (var az = 0.0; az < 360; az += 45) {
      final o = lens.to(0, az);
      _dashLine(canvas, zenith, o, grid, 2, 5);
    }

    if (s.ecliptic) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = s.nightMode
            ? const Color(0xFF7A2A22)
            : const Color(0x88C9A24B);
      Offset? prev;
      for (var l = 0.0; l <= 360; l += 2) {
        final e = eclToEq(l, 0, obliquity(sc.jd));
        final aa = eqToAltAz(e.ra, e.dec, s.lat, s.lon, sc.jd);
        if (aa.alt < 0) {
          prev = null;
          continue;
        }
        final o = lens.to(aa.alt, aa.az);
        if (prev != null) _dashLine(canvas, prev, o, p, 5, 4);
        prev = o;
      }
    }

    final pos = {for (final sv in sc.stars) sv.ref.id: sv};

    // Zoomed in, each figure also gets its name, placed after the stars' names.
    final conNames = <({Offset at, String text})>[];
    if (s.lines && dk > 0.12) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = s.nightMode ? const Color(0xFF5E1A16) : const Color(0xFF3C5186);
      for (final con in constellationData) {
        var sum = Offset.zero;
        var n = 0;
        for (final seg in con.lines) {
          final a = pos[seg[0]], b = pos[seg[1]];
          if (a == null || b == null || a.alt < 0 || b.alt < 0) continue;
          final pa = lens.to(a.alt, a.az);
          final pb = lens.to(b.alt, b.az);
          if ((pa - pb).distance > radius * 1.15 * z) continue;
          canvas.drawLine(pa, pb, p);
          sum += pa + pb;
          n += 2;
        }
        if (z >= 1.25 && n > 0) conNames.add((at: sum / n.toDouble(), text: con.th));
      }
    }

    // kind: 0 star, 1 Sun/Moon/planet, 2 deep-sky object. The names shown at
    // 1× keep their drawing order (rank 0); the extra names that zooming in
    // brings rank after them, brightest first.
    final labels =
        <({Offset at, String text, int kind, double r, double rank, int i})>[];
    final nameMag = 1.75 + 1.15 * math.log(z) / math.ln2;
    final nameAlt = 7 / z;

    for (final sv in sc.stars) {
      if (sv.alt < 0 || sv.ref.mag > s.magLim) continue;
      final vis = clampD((dk - 0.05) * 1.6, 0, 1) *
          clampD(0.35 + sv.alt / 22, 0, 1);
      if (vis <= 0.02) continue;
      final o = lens.to(sv.alt, sv.az);
      if (!inLens(o, 12)) continue;
      final rad = clampD(
              (s.magLim + 0.9 - sv.ref.mag) * 0.30 * (radius / 160), 0.55, 5.2) *
          grow;
      final col = s.nightMode ? c.star : Color(sv.ref.tint);
      if (sv.ref.mag < 1.6) {
        canvas.drawCircle(
            o,
            rad * 3.6,
            Paint()
              ..shader = ui.Gradient.radial(o, rad * 3.6, [
                col.withOpacity(vis),
                col.withOpacity(vis * 0.4),
                col.withOpacity(0),
              ], [
                0.0, 0.3, 1.0
              ]));
      }
      canvas.drawCircle(o, rad, Paint()..color = col.withOpacity(vis));
      if (s.names && sv.ref.mag < nameMag && sv.alt > nameAlt) {
        labels.add((
          at: o, text: sv.ref.shortTh, kind: 0, r: rad,
          rank: sv.ref.mag < 1.75 ? 0.0 : 1 + sv.ref.mag / 10, i: labels.length,
        ));
      }
    }

    if (dk > 0.4) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = (s.nightMode ? const Color(0xFF9A3A30) : const Color(0xFF8FD4C8))
            .withOpacity(0.65);
      final g = math.sqrt(z);
      for (final d in sc.dsos) {
        if (d.alt < 2 || d.ref.mag > s.magLim + 1.2) continue;
        final o = lens.to(d.alt, d.az);
        if (!inLens(o, 12)) continue;
        canvas.drawOval(
            Rect.fromCenter(center: o, width: 8.4 * g, height: 6.4 * g), p);
        if (s.names && z >= 2) {
          labels.add((
            at: o, text: d.ref.th.split(' (').first, kind: 2, r: 3.2 * g,
            rank: 2 + d.ref.mag / 10, i: labels.length,
          ));
        }
      }
    }

    for (var i = 0; i < sc.bodies.length; i++) {
      final b = sc.bodies[i];
      if (b.alt < -1.5) continue;
      final meta = bodies[i];
      final o = lens.to(b.alt, b.az);
      if (!inLens(o, 30)) continue;
      if (b.id == 'sun') {
        final glow = s.nightMode ? const Color(0xFFFF6A4A) : const Color(0xFFFFE9A8);
        final gr = 22 * growB;
        canvas.drawCircle(
            o,
            gr,
            Paint()
              ..shader = ui.Gradient.radial(o, gr, [
                glow,
                c.amber.withOpacity(0.53),
                glow.withOpacity(0),
              ], [
                0.0, 0.25, 1.0
              ]));
        canvas.drawCircle(o, 6.5 * growB,
            Paint()..color = s.nightMode ? const Color(0xFFFF7A58) : const Color(0xFFFFE07A));
      } else if (b.id == 'moon') {
        final ps = lens.to(sc.sun.alt, sc.sun.az);
        final limb = math.atan2(ps.dx - o.dx, -(ps.dy - o.dy));
        drawPhase(canvas, o, 7 * growB, b.illum ?? 0.5, limb,
            s.nightMode ? const Color(0xFFFFB4A0) : const Color(0xFFF2F6FF),
            s.nightMode ? const Color(0xFF3A1210) : const Color(0xFF1A2238));
      } else {
        final rad = (2.1 + (meta.size - 0.9) * 1.9 + clampD((1.5 - b.mag) * 0.35, 0, 1.6)) *
            growB;
        final col = s.nightMode ? const Color(0xFFFF8A6B) : Color(meta.color);
        if (b.mag < 1.5) {
          canvas.drawCircle(
              o,
              rad * 4,
              Paint()
                ..shader = ui.Gradient.radial(o, rad * 4, [
                  col, col.withOpacity(0.33), col.withOpacity(0),
                ], [
                  0.0, 0.3, 1.0
                ]));
        }
        canvas.drawCircle(o, rad, Paint()..color = col);
      }
      if (s.names && b.alt > 1) {
        labels.add((at: o, text: meta.th, kind: 1, r: 8 * growB, rank: 0.0, i: labels.length));
      }
    }

    // Zoomed in, a selection out of view gets an arrow on the rim instead.
    Offset? selOff;
    final sel = s.selected;
    if (sel != null) {
      final f = findInScene(sel, sc, s);
      if (f != null && f.alt > -1) {
        final o = lens.to(f.alt, f.az);
        if (zoomed && !lens.contains(o, -6)) {
          selOff = o;
        } else {
          final p = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = c.amber;
          canvas.drawCircle(o, 13, p);
          canvas.drawLine(o + const Offset(-18, 0), o + const Offset(-13, 0), p);
          canvas.drawLine(o + const Offset(13, 0), o + const Offset(18, 0), p);
          canvas.drawLine(o + const Offset(0, -18), o + const Offset(0, -13), p);
          canvas.drawLine(o + const Offset(0, 13), o + const Offset(0, 18), p);
        }
      }
    }

    // Labels last, dropping any that would collide with one already placed,
    // or, zoomed in, that would be cut off at the rim of the lens.
    final taken = <Rect>[];
    bool blocked(Rect box) =>
        taken.any((t) => t.overlaps(box)) ||
        (zoomed &&
            [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight]
                .any((q) => !lens.contains(q, -2)));
    labels.sort((a, b) =>
        a.rank != b.rank ? a.rank.compareTo(b.rank) : a.i.compareTo(b.i));
    for (final l in labels) {
      final tp = _label(
          l.text,
          l.kind == 1
              ? c.amber
              : l.kind == 2
                  ? (s.nightMode ? const Color(0xFF9A3A30) : const Color(0xFF8FD4C8))
                  : (s.nightMode ? const Color(0xFFC85B4A) : const Color(0xFFA9B7D6)),
          10.5);
      final at = Offset(l.at.dx - tp.width / 2, l.at.dy + l.r + 2);
      final box = Rect.fromLTWH(at.dx - 2, at.dy - 2, tp.width + 4, tp.height + 4);
      if (blocked(box)) continue;
      taken.add(box);
      tp.paint(canvas, at);
    }
    if (conNames.isNotEmpty) {
      // Constellation names fade in from 1.25× and give way to star names,
      // nudged up or down off a star's name before giving up.
      final fade = clampD((z - 1.25) / 0.55, 0, 1) * 0.9;
      final col = (s.nightMode ? const Color(0xFF9A3A30) : const Color(0xFF7286BC))
          .withOpacity(fade);
      for (final cn in conNames) {
        final tp = _label(cn.text, col, 11, weight: FontWeight.w500, family: fDisplay);
        for (final dy in const [0.0, -14.0, 14.0, -28.0, 28.0]) {
          final at = Offset(cn.at.dx - tp.width / 2, cn.at.dy + dy - tp.height / 2);
          final box = Rect.fromLTWH(at.dx - 3, at.dy - 1, tp.width + 6, tp.height + 2);
          if (blocked(box)) continue;
          taken.add(box);
          tp.paint(canvas, at);
          break;
        }
      }
    }
    canvas.restore();

    if (selOff != null) {
      final u = (selOff - centre) / (selOff - centre).distance;
      final t = centre + u * (radius - 11);
      final n = Offset(-u.dy, u.dx);
      canvas.drawPath(
          Path()
            ..moveTo(t.dx + u.dx * 7, t.dy + u.dy * 7)
            ..lineTo(t.dx - u.dx * 4 + n.dx * 6, t.dy - u.dy * 4 + n.dy * 6)
            ..lineTo(t.dx - u.dx * 4 - n.dx * 6, t.dy - u.dy * 4 - n.dy * 6)
            ..close(),
          Paint()..color = c.amber);
    }

    canvas.drawCircle(
        zenith,
        hr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = s.nightMode ? const Color(0xFF6A1E1A) : const Color(0xFF2E3F66));
    canvas.restore();
    if (zoomed) {
      // the edge of the lens
      canvas.drawCircle(
          centre,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = s.nightMode ? const Color(0xFF4A1414) : const Color(0xFF26355A));
    }

    // Cardinal points: beside the horizon when that point of it is in view,
    // otherwise on the rim of the lens, in the direction of that point.
    for (final entry in const [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)]) {
      final h = lens.to(0, entry.$2);
      final dh = (h - centre).distance;
      final Offset at;
      if (zoomed && dh < radius - 14) {
        final out = h - zenith;
        at = h + out / (out.distance == 0 ? 1.0 : out.distance) * 12;
      } else {
        at = centre + (h - centre) / (dh == 0 ? 1.0 : dh) * (radius + 12);
      }
      final tp = _label(
          entry.$1,
          entry.$1 == 'N'
              ? c.amber
              : (s.nightMode ? const Color(0xFFA8392E) : const Color(0xFF7F8EB0)),
          12,
          weight: FontWeight.w700,
          family: fDisplay);
      tp.paint(canvas, Offset(at.dx - tp.width / 2, at.dy - tp.height / 2));
    }
  }

  void _dashLine(Canvas canvas, Offset a, Offset b, Paint p, double on, double off) {
    final total = (b - a).distance;
    if (total < 0.5) return;
    final dir = (b - a) / total;
    var t = 0.0;
    while (t < total) {
      final e = math.min(t + on, total);
      canvas.drawLine(a + dir * t, a + dir * e, p);
      t = e + off;
    }
  }

  @override
  bool shouldRepaint(SkyDomePainter old) => old.sig != sig;
}

/// Resolve a selection against the current scene.
({double alt, double az, Star? star, Dso? dso, BodyPosition? body})?
    findInScene(Selection sel, Scene sc, AppState s) {
  if (sel.kind == 'body') {
    for (final b in sc.bodies) {
      if (b.id == sel.id) {
        return (alt: b.alt, az: b.az, star: null, dso: null, body: b);
      }
    }
    return null;
  }
  if (sel.kind == 'star') {
    for (final sv in sc.stars) {
      if (sv.ref.id == sel.id) {
        return (alt: sv.alt, az: sv.az, star: sv.ref, dso: null, body: null);
      }
    }
    final r = starById[sel.id];
    if (r == null) return null;
    final aa = eqToAltAz(r.ra, r.dec, s.lat, s.lon, sc.jd);
    return (alt: aa.alt, az: aa.az, star: r, dso: null, body: null);
  }
  for (final d in sc.dsos) {
    if (d.ref.id == sel.id) {
      return (alt: d.alt, az: d.az, star: null, dso: d.ref, body: null);
    }
  }
  return null;
}
