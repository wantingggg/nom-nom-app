/// Header spacing of the main tabs, taken from the Bite Directory list. All
/// distances are measured below the safe area, so they suit every device.
abstract final class MainHeaderSpacing {
  static const left = 20.0;

  /// Safe area to the title row.
  static const top = 18.0;

  /// The title row is as tall as its mascot, with or without one.
  static const titleRowHeight = 28.0;
  static const subtitleGap = 3.0;

  /// Safe area to the subtitle.
  static const subtitleTop = top + titleRowHeight + subtitleGap;
}
