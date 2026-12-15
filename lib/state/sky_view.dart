import '../engine/engine.dart';

/// How far the all-sky dome is zoomed in: [z] times, about the sky point
/// ([alt], [az]) that sits at the centre of the dome.
///
/// The centre is held in sky coordinates rather than pixels, so the view stays
/// on the same patch of sky when the map turns with the compass or the screen
/// changes size. It is session state: the app always opens on the whole sky.
class SkyView {
  static const double maxZoom = 6;

  final double z, alt, az;
  const SkyView._(this.z, this.alt, this.az);

  /// The whole sky: 1×, centred on the zenith.
  static const whole = SkyView._(1, 90, 0);

  /// A view clamped to what the dome can show. Zoomed in, the view may slide
  /// out past the horizon, so that something low in the west can be brought to
  /// the middle; at most the horizon comes 0.4 of a dome radius from the
  /// centre. The allowance closes smoothly to nothing at all at 1×, where the
  /// whole sky is always centred.
  factory SkyView(double z, double alt, double az) {
    z = clampD(z, 1, maxZoom);
    if (z < 1.001) return whole;
    final keep = 0.4 + 0.6 / z;
    return SkyView._(z, clampD(alt, 90 * keep / z, 90), norm360(az));
  }

  bool get zoomed => z > 1.001;
  bool get atMax => z >= maxZoom - 0.001;

  @override
  bool operator ==(Object other) =>
      other is SkyView && other.z == z && other.alt == alt && other.az == az;
  @override
  int get hashCode => Object.hash(z, alt, az);
  @override
  String toString() => 'SkyView(×${z.toStringAsFixed(2)} at '
      '${alt.toStringAsFixed(1)}°/${az.toStringAsFixed(1)}°)';
}
