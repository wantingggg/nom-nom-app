import 'package:flutter/cupertino.dart' show CupertinoThemeData;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class AppTheme {
  static const bodyFont = 'PlusJakartaSans';
  static const displayFont = 'DMSerifDisplay';
  static const condensedFont = 'Roboto_Condensed';

  /// The app's main sans-serif: San Francisco on iOS, through the name that
  /// Flutter's own iOS styles use for the system font, and the bundled Roboto
  /// on the web, which cannot use system fonts. It was never Poppins, which
  /// was not bundled; the old name is kept to avoid a wide rename.
  static const poppinsFont = kIsWeb ? 'Roboto' : 'CupertinoSystemText';

  static const background = Color(0xFFFAF8F5);
  static const darkText = Color(0xFF1E293B);
  static const mutedText = Color(0xFF64748B);
  static const brown = Color(0xFF92400E);
  static const textSelection = Color(0xFFFEF3C7);
  static const switchOffTrack = Color(0xFFD1D5DB);

  static const splashDescription = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
    height: 1.5,
    fontWeight: FontWeight.w500,
    color: mutedText,
  );

  static const splashTitle = TextStyle(
    fontFamily: condensedFont,
    fontSize: 30,
    fontWeight: FontWeight.w800,
    color: darkText,
    letterSpacing: 0,
  );

  static const brandName = TextStyle(
    fontFamily: displayFont,
    fontSize: 20,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.5,
    color: darkText,
  );

  static const aiFoodGuide = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: brown,
  );

  static const preferencePrompt = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: Color(0xFF475569),
    letterSpacing: 0.5,
  );

  static const mascotGreeting = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    color: brown,
    letterSpacing: 0.2,
  );

  static const moodChip = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
  );

  static const primaryButtonLabel = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 15,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.5,
  );

  static const secondaryButtonLabel = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );

  /// OFF state only; each switch sets its own ON colours. On iOS and macOS,
  /// Switch.adaptive ignores this, so those switches repeat the OFF colours.
  static final _switchTheme = SwitchThemeData(
    trackColor: _whenOff(switchOffTrack),
    thumbColor: _whenOff(Colors.white),
    trackOutlineColor: _whenOff(Colors.transparent),
    // An empty icon draws nothing, but gives OFF the same thumb size as ON.
    thumbIcon: const WidgetStatePropertyAll(Icon(null)),
  );

  static WidgetStateProperty<Color?> _whenOff(Color color) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? null : color,
      );

  static ThemeData get light => ThemeData(
    useMaterial3: true,
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: brown),
    switchTheme: _switchTheme,
    // For every text field and selectable text; screens set no colours of
    // their own. A field with an error keeps Flutter's error-coloured cursor.
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: brown,
      selectionColor: textSelection,
      selectionHandleColor: brown,
    ),
    // iOS takes its handle colour from here, not from the theme above.
    cupertinoOverrideTheme: const CupertinoThemeData(
      selectionHandleColor: brown,
    ),
    fontFamily: bodyFont,
    textTheme: const TextTheme(
      displayLarge: TextStyle(
        fontFamily: displayFont,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1F2937),
      ),

      headlineMedium: TextStyle(
        fontFamily: displayFont,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1F2937),
      ),

      bodyLarge: TextStyle(fontSize: 16, color: Color(0xFF475569)),

      bodyMedium: TextStyle(fontSize: 14, color: Color(0xFF475569)),
    ),
    appBarTheme: const AppBarTheme(
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontFamily: displayFont,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1F2937),
      ),
    ),
  );
}