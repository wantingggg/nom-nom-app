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

  /// Error messages. Warnings, confirmed votes and destructive buttons have
  /// colours of their own.
  static const error = Color(0xFFB91C1C);
  static const progressTrack = Color(0xFFFFF3D4);

  static const splashDescription = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
    height: 1.5,
    fontWeight: FontWeight.w500,
    color: mutedText,
  );

  static const errorMessage = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 13,
    color: error,
  );

  /// Below a text field.
  static const fieldError = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 12,
    color: error,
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

  /// Material's own button label and snackbar text, in the app's main font, so
  /// that only the font changes and no button or snackbar changes size.
  static const _buttonLabel = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.1,
    height: 1.43,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static const _snackBarText = TextStyle(
    fontFamily: poppinsFont,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.25,
    height: 1.43,
    leadingDistribution: TextLeadingDistribution.even,
    color: Colors.white,
  );

  static WidgetStateProperty<Color?> _whenOff(Color color) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? null : color,
      );

  static ThemeData get light => ThemeData(
    useMaterial3: true,
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: brown,
      linearTrackColor: progressTrack,
      refreshBackgroundColor: Colors.white,
    ),
    // Defaults for buttons that set no style of their own. Icons follow the
    // text colour, and disabled buttons keep Material's grey.
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: brown,
        textStyle: _buttonLabel,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style:
          OutlinedButton.styleFrom(
            foregroundColor: brown,
            textStyle: _buttonLabel,
          ).copyWith(
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? null
                  : const BorderSide(color: brown),
            ),
          ),
    ),
    cardTheme: const CardThemeData(color: Colors.white),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: darkText,
      contentTextStyle: _snackBarText,
    ),
    inputDecorationTheme: const InputDecorationTheme(errorStyle: fieldError),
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
