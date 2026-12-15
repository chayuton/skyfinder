// Zooming the all-sky map. The geometry is checked against what the lens must
// do by definition (a pinched point stays under the fingers, the centre stays
// on the same patch of sky as the map turns), and the gestures are driven on a
// dome inside a scrolling list, the way it sits on the sky tab, to check that
// the page and the map each get the touches meant for them.
//
//   flutter test test/sky_zoom_test.dart

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skyfinder/engine/engine.dart';
import 'package:skyfinder/painters/sky_painter.dart';
import 'package:skyfinder/state/sky_view.dart';
import 'package:skyfinder/ui/sky_dome.dart';

const double side = 360; // dome width in the widget tests
const Offset mid = Offset(side / 2, side / 2);

/// Two sky points agree when the angle between them is small.
Matcher nearSky(({double alt, double az}) want, [double tolerance = 1e-6]) =>
    predicate<({double alt, double az})>(
        (got) => angSep(got.alt, got.az, want.alt, want.az) <= tolerance,
        'a sky point within $tolerance° of ${want.alt}°/${want.az}°');

class _Blank extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {}
  @override
  bool shouldRepaint(_Blank old) => false;
}

class _Rig {
  final ValueNotifier<SkyView> view = ValueNotifier(SkyView.whole);
  final ScrollController scroll = ScrollController();
  final taps = <({double alt, double az, double zoom})>[];
  late Offset topLeft, centre;
}

Future<_Rig> pumpDome(WidgetTester tester) async {
  final rig = _Rig();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ListView(
        controller: rig.scroll,
        padding: EdgeInsets.zero,
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: SkyDome(
              width: side,
              view: rig.view,
              rotation: 0,
              painter: _Blank(),
              onTapSky: (at, zoom) =>
                  rig.taps.add((alt: at.alt, az: at.az, zoom: zoom)),
            ),
          ),
          const SizedBox(height: 2400),
        ],
      ),
    ),
  ));
  rig.topLeft = tester.getTopLeft(find.byType(SkyDome));
  rig.centre = tester.getCenter(find.byType(SkyDome));
  return rig;
}

Future<void> pinch(WidgetTester tester, Offset at, double from, double to,
    {bool vertical = false, int steps = 10}) async {
  final dir = vertical ? const Offset(0, 1) : const Offset(1, 0);
  final a = await tester.startGesture(at - dir * (from / 2));
  final b = await tester.startGesture(at + dir * (from / 2));
  final step = dir * ((to - from) / 2 / steps);
  for (var i = 0; i < steps; i++) {
    await a.moveBy(-step);
    await b.moveBy(step);
    await tester.pump();
  }
  await a.up();
  await b.up();
  await tester.pumpAndSettle();
}

void main() {
  group('มุมมองที่ซูม (SkyView)', () {
    test('1× คือทั้งฟ้า กลางภาพอยู่จุดเหนือศีรษะเสมอ', () {
      expect(SkyView(1, 20, 100), SkyView.whole);
      expect(SkyView(0.4, 20, 100), SkyView.whole);
      expect(SkyView(1.0005, 20, 100), SkyView.whole);
      expect(SkyView.whole.zoomed, isFalse);
    });

    test('ซูมได้ไม่เกิน 6 เท่า', () {
      final v = SkyView(9, 50, 370);
      expect(v.z, 6);
      expect(v.atMax, isTrue);
      expect(v.az, closeTo(10, 1e-9));
    });

    test('เลื่อนเลยขอบฟ้าได้จนขอบฟ้าอยู่ห่างกลางภาพ 0.4 ของรัศมี', () {
      // keep = 0.4 + 0.6/z, lowest centre = 90·keep/z
      expect(SkyView(2, 5, 270).alt, closeTo(31.5, 1e-9));
      expect(SkyView(6, 0, 100).alt, closeTo(7.5, 1e-9));
      expect(SkyView(3, 70, 40).alt, 70);
    });
  });

  group('เลนส์ของโดม (DomeLens)', () {
    test('ที่ 1× ตรงกับแผนที่เดิมทุกจุด', () {
      final lens = DomeLens(side, 25, SkyView.whole);
      for (final (alt, az) in [(90.0, 0.0), (45.0, 30.0), (10.0, 200.0), (0.0, 315.0)]) {
        final o = lens.to(alt, az);
        final want = domeProject(alt, az, side / 2 - 22, mid, 25);
        expect((o - want).distance, lessThan(1e-9));
      }
    });

    test('ไปแล้วกลับได้จุดเดิมบนฟ้า', () {
      final lens = DomeLens(side, 40, SkyView(3.5, 55, 130));
      for (final (alt, az) in [(55.0, 130.0), (60.0, 120.0), (48.0, 141.0), (70.0, 100.0)]) {
        expect(lens.from(lens.to(alt, az)), nearSky((alt: alt, az: az)));
      }
    });

    test('จุดที่ถ่างนิ้วค้างอยู่ใต้นิ้ว', () {
      final before = DomeLens(side, 0, SkyView(1.5, 80, 0));
      const p = Offset(230, 140);
      final a = before.from(p);
      final v = before.pin(a, p, 3);
      expect(v.z, 3);
      final after = DomeLens(side, 0, v);
      expect((after.to(a.alt, a.az) - p).distance, lessThan(1e-6));
    });

    test('แผนที่หมุนตามเข็มทิศ กลางภาพยังเป็นจุดเดิมบนฟ้า', () {
      final v = SkyView(3, 50, 120);
      for (final rot in [0.0, 37.0, 137.0, 300.0]) {
        expect(DomeLens(side, rot, v).from(mid), nearSky((alt: 50, az: 120)));
      }
    });
  });

  group('นิ้วบนแผนที่ฟ้า', () {
    testWidgets('ถ่างสองนิ้วซูมเข้า 3 เท่า และหน้าไม่เลื่อน', (tester) async {
      final rig = await pumpDome(tester);
      await pinch(tester, rig.centre, 80, 240);
      expect(rig.view.value.z, closeTo(3, 0.02));
      expect(rig.view.value.alt, 90);
      expect(rig.scroll.offset, 0);
      expect(rig.taps, isEmpty);
    });

    testWidgets('ถ่างสองนิ้วแนวตั้งก็ไม่กลายเป็นเลื่อนหน้า', (tester) async {
      final rig = await pumpDome(tester);
      await pinch(tester, rig.centre, 80, 200, vertical: true);
      expect(rig.view.value.z, closeTo(2.5, 0.02));
      expect(rig.scroll.offset, 0);
    });

    testWidgets('ถ่างนอกกลางภาพ จุดใต้นิ้วไม่ขยับ', (tester) async {
      final rig = await pumpDome(tester);
      rig.view.value = SkyView(1.5, 80, 0);
      await tester.pump();
      const local = Offset(230, 140);
      final a = DomeLens(side, 0, rig.view.value).from(local);
      await pinch(tester, rig.topLeft + local, 100, 200);
      expect(rig.view.value.z, closeTo(3, 0.03));
      expect(DomeLens(side, 0, rig.view.value).from(local), nearSky(a, 0.05));
    });

    testWidgets('ที่ 1× นิ้วเดียวเลื่อนหน้า ไม่ใช่แผนที่', (tester) async {
      final rig = await pumpDome(tester);
      await tester.dragFrom(rig.centre, const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(rig.scroll.offset, greaterThan(150));
      expect(rig.view.value, SkyView.whole);
      expect(rig.taps, isEmpty);
    });

    testWidgets('ซูมแล้ว นิ้วเดียวลากแผนที่ จุดที่จับอยู่ใต้นิ้ว และหน้าไม่เลื่อน',
        (tester) async {
      final rig = await pumpDome(tester);
      rig.view.value = SkyView(3, 60, 120);
      await tester.pump();
      const start = Offset(190, 160);
      final grabbed = DomeLens(side, 0, rig.view.value).from(start);
      final g = await tester.startGesture(rig.topLeft + start);
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(5, 12));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(rig.scroll.offset, 0);
      expect(rig.taps, isEmpty);
      final now = DomeLens(side, 0, rig.view.value).to(grabbed.alt, grabbed.az);
      expect((now - (start + const Offset(30, 72))).distance, lessThan(0.5));
    });

    testWidgets('ซูมแล้ว ลากจากมุมนอกเลนส์ยังเลื่อนหน้าได้', (tester) async {
      final rig = await pumpDome(tester);
      final v = SkyView(2.5, 60, 30);
      rig.view.value = v;
      await tester.pump();
      await tester.dragFrom(rig.topLeft + const Offset(352, 10), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(rig.scroll.offset, greaterThan(150));
      expect(rig.view.value, v);
    });

    testWidgets('แตะที่ 1× ได้จุดบนฟ้าตรงนิ้ว', (tester) async {
      final rig = await pumpDome(tester);
      await tester.tapAt(rig.topLeft + const Offset(230, 180));
      await tester.pumpAndSettle();
      expect(rig.taps, hasLength(1));
      expect(rig.taps.single.zoom, 1);
      expect(rig.taps.single.alt, closeTo(90 - 50 / (side / 2 - 22) * 90, 1e-9));
      expect(rig.taps.single.az, closeTo(270, 1e-9)); // east is on the left
    });

    testWidgets('แตะตอนซูมได้จุดบนฟ้าตรงนิ้ว พร้อมระดับซูม', (tester) async {
      final rig = await pumpDome(tester);
      rig.view.value = SkyView(4, 50, 200);
      await tester.pump();
      const local = Offset(195, 205);
      final want = DomeLens(side, 0, rig.view.value).from(local);
      await tester.tapAt(rig.topLeft + local);
      await tester.pumpAndSettle();
      expect(rig.taps, hasLength(1));
      expect(rig.taps.single.zoom, 4);
      expect((alt: rig.taps.single.alt, az: rig.taps.single.az), nearSky(want));
    });

    testWidgets('ถ่างกลับจนเกือบ 1× แล้วปล่อย จะกลับไปดูทั้งฟ้าเอง', (tester) async {
      final rig = await pumpDome(tester);
      await pinch(tester, rig.centre, 100, 150);
      expect(rig.view.value.z, closeTo(1.5, 0.02));
      await pinch(tester, rig.centre, 150, 104);
      expect(rig.view.value, SkyView.whole);
    });
  });

  group('ปุ่มซูม', () {
    testWidgets('+ ทีละ 1.6 เท่า − ถอยกลับ และป้ายพากลับไปดูทั้งฟ้า', (tester) async {
      final rig = await pumpDome(tester);
      expect(find.byIcon(Icons.zoom_out), findsNothing);
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(rig.view.value.z, closeTo(1.6, 1e-9));
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(rig.view.value.z, closeTo(2.56, 1e-9));
      expect(find.text('×2.6'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pumpAndSettle();
      expect(rig.view.value.z, closeTo(1.6, 1e-9));
      await tester.tap(find.byIcon(Icons.zoom_out));
      await tester.pumpAndSettle();
      expect(rig.view.value, SkyView.whole);
      expect(find.byIcon(Icons.zoom_out), findsNothing);
      expect(rig.taps, isEmpty);
    });

    testWidgets('+ หยุดที่ 6 เท่า', (tester) async {
      final rig = await pumpDome(tester);
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
      }
      expect(rig.view.value.z, closeTo(SkyView.maxZoom, 1e-9));
      expect(rig.view.value.atMax, isTrue);
    });
  });

  group('เมาส์และทัชแพด', () {
    testWidgets('ถ่างนิ้วบนทัชแพดซูมที่ตัวชี้', (tester) async {
      final rig = await pumpDome(tester);
      const local = Offset(220, 150);
      final a = DomeLens(side, 0, rig.view.value).from(local);
      await tester.sendEventToBinding(PointerScaleEvent(
          kind: PointerDeviceKind.mouse,
          device: 1,
          position: rig.topLeft + local,
          scale: 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(rig.view.value.z, closeTo(2, 1e-9));
      expect(DomeLens(side, 0, rig.view.value).from(local), nearSky(a, 1e-6));
    });

    testWidgets('Ctrl + ลูกกลิ้งซูม ลูกกลิ้งเปล่าเลื่อนหน้า', (tester) async {
      final rig = await pumpDome(tester);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      mouse.hover(rig.centre); // gives the scroll events below a position
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 300));
      expect(rig.view.value.z, closeTo(math.exp(0.3), 1e-9));
      expect(rig.scroll.offset, 0);

      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await tester.pumpAndSettle();
      expect(rig.scroll.offset, greaterThan(0));
      expect(rig.view.value.z, closeTo(math.exp(0.3), 1e-9));
    });
  });
}
