import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/enable_location_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';

void main() {
  for (final (name, reply, message)
      in <(String, Object? Function(String), String)>[
        (
          'location is off',
          (method) => false,
          'Location services are turned off.',
        ),
        (
          'permission is denied',
          (method) => method == 'isLocationServiceEnabled' ? true : 0,
          'Location permission was denied.',
        ),
        (
          'anything else fails',
          (method) => throw PlatformException(code: 'secret detail'),
          'Couldn’t set your location. Please try again.',
        ),
      ]) {
    testWidgets('explains in plain words when $name', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (call) async => reply(call.method),
      );
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const EnableLocationScreen()),
      );
      final enable = find.widgetWithText(FilledButton, 'Enable location');
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(tester.widget<FilledButton>(enable).onPressed, isNotNull);
    });
  }
}
