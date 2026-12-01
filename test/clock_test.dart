// The observer's clock. Every time and date the app shows is read off Thai
// time for a place in Thailand, whatever zone the machine is set to, so this
// file passes on a CI runner set to UTC exactly as it would on a phone in
// Bangkok. That is the point of it: before the fix, the same instant read
// 05:00 on the phone and 22:00 the day before on the runner.
//
// Sunrise and sunset below come from the JavaScript original of the engine,
// to the second: in Bangkok sunrise on 2 Dec 2569 is 06:25:48, on 3 Dec
// 06:26:21, and sunset on 2 Dec is 17:48:42. The times tested sit well clear
// of those, so a few seconds of drift in the port cannot flip a result.
//
//   flutter test          (or: dart test)

import 'package:flutter_test/flutter_test.dart';
import 'package:skyfinder/engine/calendar.dart';
import 'package:skyfinder/engine/clock.dart';
import 'package:skyfinder/engine/engine.dart';
import 'package:skyfinder/engine/sky.dart';

const double bkkLat = 13.7563, bkkLon = 100.5018, bkkH = 5.0;

int utcMs(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) =>
    DateTime.utc(y, mo, d, h, mi, s).millisecondsSinceEpoch;

/// The instant at [h]:[mi] on [d] Dec 2026 in Thailand.
int bangkokMs(int d, int h, int mi) => utcMs(2026, 12, d, h, mi) - 7 * 3600000;

void main() {
  setUp(() => observerClock = ObserverClock.thai);

  group('เขตเวลาตามตำแหน่ง', () {
    test('ทั่วประเทศไทยใช้เวลาประเทศไทย', () {
      const places = [
        (13.7563, 100.5018), // กรุงเทพฯ
        (20.43, 99.88), // แม่สาย เหนือสุด
        (5.77, 101.07), // เบตง ใต้สุด
        (15.33, 105.49), // โขงเจียม ตะวันออกสุด
        (19.30, 97.97), // แม่ฮ่องสอน
        (18.5737, 98.4822), // หอดูดาวแห่งชาติ ดอยอินทนนท์
        (8.65, 97.64), // หมู่เกาะสิมิลัน
      ];
      for (final p in places) {
        expect(inThailand(p.$1, p.$2), isTrue, reason: '$p');
        expect(ObserverClock.at(p.$1, p.$2).followsDevice, isFalse,
            reason: '$p');
      }
    });

    test('นอกประเทศไทยใช้เขตเวลาของเครื่อง', () {
      const places = [
        (35.68, 139.77), // โตเกียว
        (51.48, 0.0), // กรีนิช
        (16.87, 96.20), // ย่างกุ้ง
        (3.14, 101.69), // กัวลาลัมเปอร์
        (-33.87, 151.21), // ซิดนีย์
      ];
      for (final p in places) {
        expect(inThailand(p.$1, p.$2), isFalse, reason: '$p');
        expect(ObserverClock.at(p.$1, p.$2).followsDevice, isTrue,
            reason: '$p');
      }
    });
  });

  group('นาฬิกาเวลาประเทศไทย', () {
    const clock = ObserverClock.thai;

    test('05:00 ที่กรุงเทพฯ คือ 22:00 UTC ของวันก่อน', () {
      final w = clock.wall(utcMs(2026, 12, 1, 22));
      expect([w.year, w.month, w.day, w.hour, w.minute], [2026, 12, 2, 5, 0]);
      // Carried in a UTC DateTime so nothing reads it through the device.
      expect(w.isUtc, isTrue);
    });

    test('วันในประเทศไทยเริ่มเวลา 17:00 UTC ของวันก่อน', () {
      expect(clock.midnight(2026, 12, 2), utcMs(2026, 12, 1, 17));
      expect(clock.midnight(2027, 1, 1), utcMs(2026, 12, 31, 17));
      // A day past the end of the month rolls over, as in DateTime.utc.
      expect(clock.midnight(2026, 12, 32), utcMs(2026, 12, 31, 17));
    });

    test('ป้ายเขตเวลา', () {
      expect(clock.label(utcMs(2026, 12, 1, 22)), 'UTC+7');
    });

    test('เขตเวลาของเครื่องอ่านตรงกับ DateTime ของเครื่อง', () {
      final ms = utcMs(2026, 12, 1, 22);
      final local = DateTime.fromMillisecondsSinceEpoch(ms);
      final w = ObserverClock.device.wall(ms);
      expect([w.year, w.month, w.day, w.hour, w.minute],
          [local.year, local.month, local.day, local.hour, local.minute]);
      expect(ObserverClock.device.midnight(local.year, local.month, local.day),
          DateTime(local.year, local.month, local.day).millisecondsSinceEpoch);
    });
  });

  group('เวลาที่แอปแสดงเป็นเวลาไทย', () {
    test('นาฬิกาและวันที่', () {
      final now = observerClock.wall(bangkokMs(2, 5, 0));
      expect(fmtClock(now), '05:00');
      expect(fmtDate(now), '2 ธ.ค. 2569');
      expect(fmtTime(jdFromMs(utcMs(2026, 12, 2, 10, 48, 30))), '17:48');
    });

    test('จันทร์ดับ 7 ม.ค. 2027 เวลา 20:24 UTC ตรงกับ 8 ม.ค. 2570 03:24 น.', () {
      // The New Moon calendar_test.dart pins against USNO. In Thailand it
      // falls on the next calendar day, which is the whole reason the date
      // has to come off Thai time and not off whatever the device says.
      final nm =
          PhaseEvent(Phase.newMoon, jdFromMs(utcMs(2027, 1, 7, 20, 24, 30)));
      expect(fmtDate(nm.local), '8 ม.ค. 2570');
      expect(fmtTime(nm.jd), '03:24');
    });

    test('เที่ยงคืนของวันที่ 2 ธ.ค. 2569', () {
      expect(localMidnightJd(DateTime.utc(2026, 12, 2)),
          jdFromMs(utcMs(2026, 12, 1, 17)));
    });
  });

  group('คืนนี้คือคืนไหน', () {
    DateTime night(int d, int h, int mi) => nightStart(
        observerClock.wall(bangkokMs(d, h, mi)), bkkLat, bkkLon, bkkH);

    test('ก่อนดวงอาทิตย์ขึ้น ยังเป็นคืนที่เริ่มเมื่อวาน', () {
      expect(night(2, 5, 0), DateTime.utc(2026, 12, 1));
      expect(night(2, 6, 10), DateTime.utc(2026, 12, 1));
      expect(night(3, 0, 30), DateTime.utc(2026, 12, 2));
    });

    test('ดวงอาทิตย์ขึ้นแล้ว คืนนี้คือคืนที่กำลังจะมาถึง', () {
      // Under the old noon rule the first two were still 1 Dec.
      expect(night(2, 7, 0), DateTime.utc(2026, 12, 2));
      expect(night(2, 9, 0), DateTime.utc(2026, 12, 2));
      expect(night(2, 13, 0), DateTime.utc(2026, 12, 2));
      expect(night(2, 21, 30), DateTime.utc(2026, 12, 2));
    });

    test('ตารางคืนนี้ที่เปิดตอนเช้าเป็นของคืนที่กำลังมาถึง', () {
      final a = almanac(night(2, 9, 0), bkkLat, bkkLon, bkkH);
      expect(a.jd0, jdFromMs(utcMs(2026, 12, 1, 17)));
      expect(fmtTime(a.ev.set), '17:48');
    });
  });

  group('ปฏิทินคืนฟ้ามืดนับวันตามเวลาไทย', () {
    test('คืนแรกเริ่มที่เที่ยงคืนตามเวลาไทย', () {
      final nights =
          nightCalendar(DateTime.utc(2026, 12, 2), 3, bkkLat, bkkLon, bkkH);
      expect(nights.map((n) => n.evening.day).toList(), [2, 3, 4]);
      final pinned = nightQualityAt(
          DateTime.utc(2026, 12, 2), bkkLat, bkkLon, bkkH,
          jdOverride: jdFromMs(utcMs(2026, 12, 1, 17)));
      expect(nights.first.darkHours, pinned.darkHours);
      expect(nights.first.moonFreeHours, pinned.moonFreeHours);
    });
  });
}
