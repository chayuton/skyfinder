// The clock every time and date in the app is read from: the observer's, not
// the device's.
//
// Every place on the app's own list is in Thailand, and Thailand keeps one
// zone, UTC+7, all year round. A phone, a PC or a browser can be set to any
// zone at all, though: a lab machine left on UTC, a laptop still on its
// factory default, a browser that reports UTC to resist fingerprinting. Read
// through such a zone, the app opened at 22:00 of the day before for someone
// standing in Bangkok at 05:00, gave sunset as 10:48, and put the wrong night
// under "tonight". So a place in Thailand always gets Thai time, whatever the
// device says, and only a place outside, for which the app has no zone table
// to consult, falls back to the device's own zone.
//
// Free of Flutter imports like the rest of the engine.

/// Thailand's offset from UTC. There is no daylight saving, so it never moves.
const Duration thaiOffset = Duration(hours: 7);

/// Whether a point keeps Thai time, as far as the app can tell.
///
/// A generous box: 5°37′N at Betong to 20°28′N at Mae Sai, and 97°21′E in Mae
/// Hong Son to 105°38′E in Ubon Ratchathani, wide enough for the Similan and
/// Surin islands. It also takes in a strip of Myanmar, half an hour behind,
/// and the north of Malaysia, an hour ahead. Nothing on the app's list is in
/// either, and a coordinate typed in there reads Thai time, under an hour out.
bool inThailand(double lat, double lon) =>
    lat >= 5.5 && lat <= 20.6 && lon >= 97.2 && lon <= 105.7;

/// Turns instants into the observer's wall-clock time and back.
///
/// A wall-clock time is carried in a UTC [DateTime] whose fields read as the
/// observer's clock: `wall(ms).hour` is the hour in Bangkok. Its
/// `millisecondsSinceEpoch` is therefore not the instant, and it must never
/// meet `toLocal()` or the plain `DateTime(...)` constructor, both of which
/// read the device's zone. That is the path the device's zone used to leak in.
class ObserverClock {
  /// A fixed offset from UTC, or null to follow the device's zone.
  final Duration? fixed;

  const ObserverClock._(this.fixed);

  /// Thai time.
  static const ObserverClock thai = ObserverClock._(thaiOffset);

  /// Whatever zone the device is set to, daylight saving and all.
  static const ObserverClock device = ObserverClock._(null);

  /// The clock for an observer at [lat], [lon].
  static ObserverClock at(double lat, double lon) =>
      inThailand(lat, lon) ? thai : device;

  bool get followsDevice => fixed == null;

  /// Offset from UTC in force at the instant [ms].
  Duration offsetAt(int ms) =>
      fixed ?? DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset;

  /// The observer's wall clock at the instant [ms].
  DateTime wall(int ms) => DateTime.fromMillisecondsSinceEpoch(
      ms + offsetAt(ms).inMilliseconds,
      isUtc: true);

  /// The instant at which the observer's calendar day [y]-[m]-[d] begins.
  /// Days past the end of a month roll over, as they do in [DateTime.utc].
  int midnight(int y, int m, int d) {
    final w = DateTime.utc(y, m, d).millisecondsSinceEpoch;
    // A device zone with daylight saving can change its offset between the
    // first guess and the answer; asking again at the guess settles it.
    final guess = w - offsetAt(w).inMilliseconds;
    return w - offsetAt(guess).inMilliseconds;
  }

  /// "UTC+7", "UTC−3:30" and so on, for the offset in force at [ms].
  String label(int ms) {
    final m = offsetAt(ms).inMinutes;
    final a = m.abs();
    final mm = a % 60;
    final sign = m < 0 ? '−' : '+';
    final tail = mm == 0 ? '' : ':${mm.toString().padLeft(2, '0')}';
    return 'UTC$sign${a ~/ 60}$tail';
  }
}

/// The clock the whole app reads from. `AppState` points it at the observer
/// whenever the place changes. It starts on Thai time, which is right for the
/// default place, Bangkok.
ObserverClock observerClock = ObserverClock.thai;
