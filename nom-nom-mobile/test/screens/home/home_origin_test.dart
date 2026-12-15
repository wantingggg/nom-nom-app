import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/screens/home/home_origin.dart';

const _gps = LatLng(5.4, 100.3);
final _ipoh = findMalaysianArea('Ipoh')!;
final _sunway = findMalaysianArea('Bandar Sunway')!;

HomeOriginResolver _resolver({
  Future<LatLng> Function()? position,
  Future<String?> Function(LatLng)? locality,
  Duration timeout = const Duration(seconds: 20),
}) => HomeOriginResolver(
  requestPosition: position ?? () async => _gps,
  lookupLocality: locality ?? (_) async => 'George Town',
  profileTimeout: timeout,
  positionTimeout: timeout,
  localityTimeout: timeout,
);

Future<Map<String, dynamic>> Function() _profile(Map<String, dynamic> value) =>
    () async => value;

void _expectFallback(HomeOrigin origin) {
  expect(origin.isFallback, isTrue);
  expect(origin.isResolving, isFalse);
  expect(origin.target, _sunway.location);
  final request = origin.toRequestOrigin();
  expect(request.source, RecommendationOriginSource.selectedArea);
  expect(request.label, 'Bandar Sunway');
}

void main() {
  test('a saved area is used without asking for GPS', () async {
    for (final (saved, name) in [
      ('Ipoh', 'Ipoh'),
      ('Sunway', 'Bandar Sunway'),
    ]) {
      var asked = 0;
      final resolver = _resolver(
        position: () async {
          asked++;
          return _gps;
        },
      );
      await resolver.resolveSaved(
        _profile({'useCurrentLocation': false, 'baseArea': saved}),
      );
      expect(resolver.origin.areaName, name);
      expect(resolver.origin.target, findMalaysianArea(name)!.location);
      expect(resolver.origin.isFallback, isFalse);
      expect(asked, 0);
    }
  });

  test('current location uses GPS coordinates, name and source', () async {
    final resolver = _resolver();
    await resolver.resolveSaved(_profile({'useCurrentLocation': true}));
    final origin = resolver.origin.toRequestOrigin();
    expect(origin.source, RecommendationOriginSource.gps);
    expect((origin.latitude, origin.longitude), (5.4, 100.3));
    expect(origin.label, 'George Town');
  });

  test('coordinates are kept when the place name cannot be found', () async {
    for (final locality in <Future<String?> Function(LatLng)>[
      (_) async => throw StateError('no web implementation'),
      (_) => throw TypeError(),
      (_) async => null,
      (_) => Completer<String?>().future,
    ]) {
      final resolver = _resolver(
        locality: locality,
        timeout: const Duration(milliseconds: 20),
      );
      final outcome = await resolver.resolveSaved(
        _profile({'useCurrentLocation': true}),
      );
      expect(outcome, HomeLocationOutcome.moved);
      expect(resolver.origin.target, _gps);
      expect(resolver.origin.areaName, 'Current location');
      expect(resolver.origin.isFallback, isFalse);
    }
  });

  test('without GPS: every case with no valid area is a fallback', () async {
    for (final load in [
      _profile({'useCurrentLocation': true, 'selectedArea': 'Ipoh'}),
      _profile({'useCurrentLocation': false}),
      _profile({'useCurrentLocation': false, 'baseArea': 'Atlantis'}),
      () async => throw StateError('offline'),
    ]) {
      final resolver = _resolver(position: () async => throw 'denied');
      expect(
        await resolver.resolveSaved(load),
        HomeLocationOutcome.unavailable,
      );
      _expectFallback(resolver.origin);
    }
  });

  test('an unanswered GPS request times out into the fallback', () async {
    final resolver = _resolver(
      position: () => Completer<LatLng>().future,
      timeout: const Duration(milliseconds: 20),
    );
    await resolver.resolveSaved(_profile({'useCurrentLocation': true}));
    _expectFallback(resolver.origin);
  });

  test('a late GPS answer cannot replace a newer choice', () async {
    for (final fails in [false, true]) {
      final gps = Completer<LatLng>();
      final resolver = _resolver(position: () => gps.future);
      final pending = resolver.resolveSaved(
        _profile({'useCurrentLocation': true}),
      );
      await pumpEventQueue();
      resolver.selectArea(_ipoh);
      fails ? gps.completeError('denied') : gps.complete(_gps);
      expect(await pending, HomeLocationOutcome.superseded);
      expect(resolver.origin.areaName, 'Ipoh');
      expect(resolver.origin.isFallback, isFalse);
    }
  });

  test('a late place name cannot replace a searched map position', () async {
    final name = Completer<String?>();
    final resolver = _resolver(locality: (_) => name.future)..selectArea(_ipoh);
    final pending = resolver.useCurrentLocation();
    await pumpEventQueue();
    const searched = LatLng(3, 101);
    resolver.selectMapPosition(searched);
    name.complete('George Town');
    expect(await pending, HomeLocationOutcome.superseded);
    expect(resolver.origin.target, searched);
    expect(resolver.origin.toRequestOrigin().label, 'Selected map position');
  });

  test('a failed current-location request keeps the chosen area', () async {
    final resolver = _resolver(position: () async => throw 'denied')
      ..selectArea(_ipoh);
    expect(
      await resolver.useCurrentLocation(),
      HomeLocationOutcome.unavailable,
    );
    expect(resolver.origin.areaName, 'Ipoh');
  });

  test('choosing an area or map position ends the fallback', () async {
    for (final choose in <void Function(HomeOriginResolver)>[
      (r) => r.selectArea(_ipoh),
      (r) => r.selectMapPosition(_gps),
    ]) {
      final resolver = _resolver(position: () async => throw 'denied');
      await resolver.resolveSaved(_profile({}));
      choose(resolver);
      expect(resolver.origin.isFallback, isFalse);
    }
  });

  test('an account change discards the previous account\'s location', () async {
    final gps = Completer<LatLng>();
    final resolver = _resolver(position: () => gps.future);
    final pending = resolver.resolveSaved(
      _profile({'useCurrentLocation': true}),
    );
    await pumpEventQueue();
    resolver.reset();
    gps.complete(_gps);
    expect(await pending, HomeLocationOutcome.superseded);
    expect(resolver.origin.isResolving, isTrue);
    expect(resolver.origin.target, _sunway.location);
  });
}
