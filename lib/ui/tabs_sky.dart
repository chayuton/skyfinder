import 'package:flutter/material.dart';

import '../engine/engine.dart';
import '../engine/sky.dart';
import '../painters/sky_painter.dart';
import '../state/app_state.dart';
import '../state/sky_view.dart';
import 'sky_dome.dart';
import 'theme.dart';
import 'widgets.dart';

class SkyTabView extends StatelessWidget {
  final AppState s;
  final Scene sc;
  final void Function(Selection) onPick;
  const SkyTabView(
      {super.key, required this.s, required this.sc, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final c = SkyColors.of(context);
    final compact = compactPhone(context);
    final wide = landscapeLikeLayout(context);
    final timeButtons = Wrap(
      spacing: compact ? 4 : 5,
      runSpacing: compact ? 4 : 5,
      alignment: WrapAlignment.end,
      children: [
        _step(context, '−1ชม', () => s.nudgeOffset(-60)),
        _step(context, '−10น', () => s.nudgeOffset(-10)),
        _step(context, 'ตอนนี้', () => s.setOffset(0)),
        _step(context, '+10น', () => s.nudgeOffset(10)),
        _step(context, '+1ชม', () => s.nudgeOffset(60)),
      ],
    );
    return ListView(
      padding: EdgeInsets.fromLTRB(
          compact ? 12 : 16, 2, compact ? 12 : 16, 96 + MediaQuery.of(context).padding.bottom),
      children: [
        LayoutBuilder(
          builder: (_, box) {
            final w = box.maxWidth;
            return SkyDome(
              width: w,
              view: s.skyView,
              rotation: mapRotation(s),
              painter: SkyDomePainter(sc, s, c),
              onTapSky: _pickAt,
            );
          },
        ),
        SizedBox(height: compact ? 8 : 10),
        Wrap(
          spacing: compact ? 5 : 6,
          runSpacing: compact ? 5 : 6,
          children: [
            Tog('เส้นกลุ่มดาว', s.lines, () => s.toggle('lines')),
            Tog('ชื่อดาว', s.names, () => s.toggle('names')),
            Tog('ทางช้างเผือก', s.milky, () => s.toggle('milky')),
            Tog('เส้นสุริยวิถี', s.ecliptic, () => s.toggle('ecliptic')),
            Tog('หมุนตามเข็มทิศ', s.faceLock, () => s.toggle('faceLock'), hot: true),
          ],
        ),
        SkyCard(
          padding: EdgeInsets.fromLTRB(compact ? 11 : 13, compact ? 9 : 11, compact ? 11 : 13, compact ? 10 : 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: crossAxisAlignmentForTablet(wide),
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Eyebrow(fmtDate(s.now)),
                        Text(fmtClock(s.now),
                            style: TextStyle(
                                fontFamily: fMono,
                                fontSize: compact ? 15 : 17,
                                color: c.fg)),
                      ],
                    ),
                  ),
                  if (wide)
                    Expanded(child: Align(alignment: Alignment.centerRight, child: timeButtons))
                  else
                    timeButtons,
                ],
              ),
              Slider(
                value: s.offsetMinutes.toDouble(),
                min: -720,
                max: 720,
                divisions: 288,
                onChanged: (v) => s.setOffset(v.round()),
              ),
            ],
          ),
        ),
        SkyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('เด่นบนฟ้าตอนนี้',
                  style: Theme.of(context).textTheme.titleMedium),
              ..._highlights(context),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 10),
          child: ValueListenableBuilder<SkyView>(
            valueListenable: s.skyView,
            builder: (context, v, _) => Text(
              'ดวงอาทิตย์อยู่ที่ ${sc.sunAlt.toStringAsFixed(1)}° '
              '${sc.sunAlt > 0 ? 'เหนือ' : 'ใต้'}ขอบฟ้า · '
              '${darknessLabel(sc.sunAlt)} · แตะที่ดาวบนแผนที่เพื่อดูรายละเอียด · '
              '${v.zoomed ? 'ลากเพื่อเลื่อนดูส่วนอื่น' : 'ถ่างสองนิ้วหรือกด + เพื่อซูม'}',
              style: TextStyle(
                  fontSize: compact ? 10.8 : 11.5,
                  height: 1.6,
                  color: c.dim),
            ),
          ),
        ),
      ],
    );
  }

  Widget _step(BuildContext context, String label, VoidCallback onTap) {
    final c = SkyColors.of(context);
    final compact = compactPhone(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 8, vertical: compact ? 2.5 : 3),
        decoration: BoxDecoration(
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: compact ? 10.5 : 11.5,
                fontFamily: fMono,
                color: c.muted)),
      ),
    );
  }

  /// The object nearest a tap. Distances are judged as they look on screen:
  /// zoomed in, a fingertip covers less sky, so it can pick out one of two
  /// close stars.
  void _pickAt(({double alt, double az}) u, double zoom) {
    if (u.alt < -3) return;
    Selection? best;
    var bd = 7.0;
    for (final b in sc.bodies) {
      if (b.alt < -1) continue;
      final d = angSep(u.alt, u.az, b.alt, b.az) * zoom;
      if (d < bd) {
        bd = d;
        best = Selection('body', b.id);
      }
    }
    for (final sv in sc.stars) {
      if (sv.alt < 0 || sv.ref.mag > s.magLim) continue;
      final d = angSep(u.alt, u.az, sv.alt, sv.az) * zoom + sv.ref.mag * 0.25;
      if (d < bd) {
        bd = d;
        best = Selection('star', sv.ref.id);
      }
    }
    for (final o in sc.dsos) {
      if (o.alt < 0) continue;
      final d = angSep(u.alt, u.az, o.alt, o.az) * zoom;
      if (d < bd) {
        bd = d;
        best = Selection('dso', o.ref.id);
      }
    }
    if (best != null) onPick(best);
  }

  List<Widget> _highlights(BuildContext context) {
    final c = SkyColors.of(context);
    final rows = <Widget>[];
    final ranked = <({BodyPosition b, Body meta, double score})>[];
    for (var i = 0; i < sc.bodies.length; i++) {
      final b = sc.bodies[i];
      final meta = bodies[i];
      if (b.id == 'sun') {
        if (b.alt > -1) ranked.add((b: b, meta: meta, score: 100));
        continue;
      }
      if (b.alt < 0) continue;
      if (b.id == 'moon') {
        ranked.add((b: b, meta: meta, score: 99));
        continue;
      }
      if (b.mag > 6) continue;
      ranked.add((b: b, meta: meta, score: 50 - b.mag));
    }
    ranked.sort((a, b) => b.score.compareTo(a.score));
    for (final r in ranked) {
      final extra = r.b.id == 'moon'
          ? 'สว่าง ${((r.b.illum ?? 0) * 100).round()}% · ${moonPhaseName(r.b)}'
          : r.b.id == 'sun'
              ? 'กลางวัน'
              : 'โชติมาตร ${r.b.mag.toStringAsFixed(1)}';
      rows.add(ObjectRow(
        name: r.meta.th,
        sub: extra,
        badge: r.b.id == 'moon' ? '☾' : '●',
        right: '${r.b.altApp.round()}°',
        sub2: '${compassShort(r.b.az)} ${r.b.az.round()}°',
        colour: s.nightMode ? const Color(0xFFFF8A6B) : Color(r.meta.color),
        onTap: () => onPick(Selection('body', r.b.id)),
      ));
    }
    final bright = sc.stars.where((x) => x.alt > 8 && x.ref.mag < 1.6).toList()
      ..sort((a, b) => a.ref.mag.compareTo(b.ref.mag));
    for (final sv in bright.take(5)) {
      final con = conById[sv.ref.con];
      rows.add(ObjectRow(
        name: sv.ref.shortTh,
        sub: '${con != null ? 'กลุ่มดาว${con.th} · ' : ''}'
            'โชติมาตร ${sv.ref.mag.toStringAsFixed(1)}',
        badge: '✦',
        right: '${refract(sv.alt).round()}°',
        sub2: '${compassShort(sv.az)} ${sv.az.round()}°',
        colour: s.nightMode ? c.star : Color(sv.ref.tint),
        onTap: () => onPick(Selection('star', sv.ref.id)),
      ));
    }
    if (rows.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('ยังไม่มีวัตถุสว่างเหนือขอบฟ้าในเวลานี้',
              style: TextStyle(fontSize: 12.5, color: c.muted)),
        )
      ];
    }
    return rows;
  }
}

CrossAxisAlignment crossAxisAlignmentForTablet(bool wide) =>
    wide ? CrossAxisAlignment.center : CrossAxisAlignment.end;

