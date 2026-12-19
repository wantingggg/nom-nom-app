import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_followup_answers.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_historical_recommendations.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

import 'assistant_paging_fixtures.dart';

// Server replies are mocked: these tests cover answers, not Gemini's wording.

typedef _Place = ({
  String? name,
  double? rating,
  int? reviews,
  (int, int)? price,
  String? level,
  double? km,
  double? lat,
});

const _Place _plain = (
  name: null,
  rating: null,
  reviews: null,
  price: null,
  level: null,
  km: null,
  lat: null,
);

/// Restaurants numbered from [first]; Match falls with position.
Map<String, dynamic> _results(
  int count, {
  int first = 1,
  Map<int, _Place> places = const {},
  Map<String, Object> origin = const {
    'source': 'gps',
    'latitude': 3.0,
    'longitude': 101.0,
    'label': 'Current location',
  },
}) {
  final base = recommendationJson('x');
  return {
    ...base,
    'origin': origin,
    'mainResults': [
      for (var i = 0; i < count; i++)
        () {
          final number = first + i;
          final place = places[number] ?? _plain;
          return {
            ...(base['mainResults'] as List).first as Map<String, dynamic>,
            'restaurant': {
              'placeId': 'place-$number',
              'name': place.name ?? 'Cafe $number',
              'latitude': place.lat ?? 3.0,
              'longitude': 101.0,
              'rating': place.rating,
              'userRatingCount': place.reviews,
              'priceLevel': place.level,
              if (place.price case (final low, final high))
                'priceRange': {
                  'startPrice': {'currencyCode': 'MYR', 'units': '$low'},
                  'endPrice': {'currencyCode': 'MYR', 'units': '$high'},
                },
            },
            'distanceKm': place.km,
            'topsisRank': i + 1,
            'displayPosition': i + 1,
            'relativeCloseness': 0.9 - i * 0.02,
          };
        }(),
    ],
    'counts': {
      'received': count,
      'eligible': count,
      'main': count,
      'alternatives': 0,
      'excluded': 0,
    },
  };
}

AssistantListSegment _segment(
  int count, {
  int first = 1,
  int? shown,
  Map<int, _Place> places = const {},
  Map<String, Object>? origin,
}) {
  final segment = AssistantListSegment(
    RecommendationResponse.fromJson(
      origin == null
          ? _results(count, first: first, places: places)
          : _results(count, first: first, places: places, origin: origin),
    ),
  );
  // `shown` counts whole batches of five, as "more options" adds them.
  for (var start = 5; shown != null && start < shown; start += 5) {
    segment.batches.add([
      for (var i = start; i < start + 5 && i < shown; i++) i,
    ]);
  }
  return segment;
}

AssistantAnswer _ask(
  Map<String, Object?> followup,
  List<AssistantListSegment> segments, {
  AssistantCurrentLocation? location,
}) => answerAssistantFollowup(AssistantFollowup.fromJson(followup), [
  AssistantShownList(segments),
], location: location);

List<String> _bold(AssistantAnswer answer) => [
  for (final part in answer.parts)
    if (part.bold) part.text,
];

List<String> _ids(AssistantAnswer answer) => [
  for (final card in answer.cards) card.item.restaurant.placeId,
];

Map<String, Object> _at(int index, {String from = 'start', Object? batch}) => {
  'kind': 'position',
  'index': index,
  'from': from,
  'batch': ?batch,
};

_Place _with({
  String? name,
  double? rating,
  int? reviews,
  (int, int)? price,
  String? level,
  double? km,
  double? lat,
}) => (
  name: name,
  rating: rating,
  reviews: reviews,
  price: price,
  level: level,
  km: km,
  lat: lat,
);

AssistantCurrentLocation _fix({
  double lat = 3.0,
  double accuracy = 20,
  Duration age = Duration.zero,
}) => AssistantCurrentLocation(
  latitude: lat,
  longitude: 101.0,
  accuracyMeters: accuracy,
  capturedAt: DateTime.now().subtract(age),
);

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Server implements AssistantCallableClient {
  _Server(this.replies);
  final List<Object> replies;
  final requests = <Map<String, dynamic>>[];
  int revision = 0;

  List<Map<String, dynamic>> get turns =>
      requests.where((request) => request['action'] == 'turn').toList();

  @override
  Future<Object?> call(String name, Map<String, dynamic> data) async {
    requests.add(data);
    switch (data['action']) {
      case 'list_chats_page':
        return {
          'status': 'session_page',
          'sessions': <Object>[],
          'nextCursor': null,
        };
      case 'new_chat':
        revision = 0;
        return {
          'status': 'session_created',
          'session': sessionJson(sessionA, 0),
        };
    }
    final reply = replies.removeAt(0);
    if (reply is Exception) throw reply;
    revision++;
    return {
      ...reply as Map<String, dynamic>,
      'session': sessionJson(sessionA, revision),
    };
  }
}

AssistantService _service(_Server server) =>
    AssistantService(callableClient: server, authState: _Auth(), enabled: true);

Map<String, dynamic> _found(
  Map<String, dynamic> results,
  String generation, {
  String? additional,
  String? focus,
  Map<String, Object>? display,
}) => {
  'status': 'recommendation',
  'recommendation': results,
  'notices': <Object>[],
  'recommendationReference': {
    'messageId': 'message-$generation',
    'generationId': generation,
  },
  'additionalSearch': ?additional,
  'answerFocus': ?focus,
  'display': ?display,
};

Map<String, dynamic> _more(int start, int count, String generation) => {
  'status': 'more_results',
  'more': {
    'positions': [for (var i = 0; i < count; i++) start + i],
    'generationId': generation,
    'mainPlaceIds': [for (var i = 1; i <= count; i++) 'place-${start + i}'],
    'alternativePlaceIds': <String>[],
    'mainRanks': [for (var i = 1; i <= count; i++) start + i],
    'alternativeRanks': <int>[],
  },
  'recommendationReference': {
    'messageId': 'batch-$start',
    'generationId': generation,
  },
};

Map<String, dynamic> _question(Map<String, Object?> followup) => {
  'status': 'followup',
  'followup': {'intent': 'compare', ...followup},
};

Future<AssistantController> _open(_Server server) async {
  final controller = AssistantController(_service(server));
  await controller.newChat();
  return controller;
}

void main() {
  group('references', () {
    final list = [_segment(18, shown: 10)];
    List<String> pick(List<Object> references, {String scope = 'shown'}) =>
        _ids(
          _ask({
            'metric': 'overview',
            'references': references,
            'scope': scope,
          }, list),
        );

    test('resolve across every batch shown', () {
      expect(pick([_at(1), _at(1, from: 'end')]), ['place-1', 'place-10']);
      expect(pick([_at(3), _at(8)]), ['place-3', 'place-8']);
      expect(
        pick([
          {'kind': 'range', 'count': 2, 'from': 'start'},
        ], scope: 'latest_batch'),
        ['place-6', 'place-7'],
      );
      expect(pick([_at(1, batch: 'previous'), _at(2, batch: 'previous')]), [
        'place-1',
        'place-2',
      ]);
      expect(pick([_at(2, batch: 1), _at(3, batch: 2)]), [
        'place-2',
        'place-8',
      ]);
      expect(
        pick([
          {'kind': 'range', 'count': 3, 'from': 'start'},
        ]),
        ['place-1', 'place-2', 'place-3'],
      );
    });

    test('never reach restaurants that were not shown', () {
      final answer = _ask({
        'references': [_at(11)],
      }, list);
      expect(answer.text, contains('shown 10 restaurants'));
      expect(answer.cards, isEmpty);
      final hidden = _ask(
        {'metric': 'most_reviews'},
        [
          _segment(
            18,
            shown: 10,
            places: {
              4: _with(reviews: 500),
              9: _with(reviews: 900),
              15: _with(reviews: 9000),
            },
          ),
        ],
      );
      expect(_ids(hidden), ['place-9']);
      expect(hidden.text, contains("of the 10 places I've shown you"));
      expect(hidden.text, contains('900 Google reviews'));
    });

    test('names allow typing mistakes and ask when ambiguous', () {
      final named = [
        _segment(
          3,
          places: {
            1: _with(name: 'Kenny Hills Bakers'),
            2: _with(name: 'Sushi Zanmai Sunway'),
            3: _with(name: 'Sushi Zanmai Pyramid'),
          },
        ),
      ];
      AssistantAnswer byName(String name) => _ask({
        'intent': 'details',
        'references': [
          {'kind': 'name', 'text': name},
        ],
      }, named);
      expect(_ids(byName('kenny hils')), ['place-1']);
      expect(_ids(byName('Zanmai Pyramid')), ['place-3']);
      expect(byName('sushi zanmai').text, contains('More than one restaurant'));
      expect(byName('Village Park').text, contains("can't find"));
    });
  });

  group('metrics', () {
    test('rating ties, missing data and all-missing data are stated', () {
      final answer = _ask(
        {'metric': 'highest_rating'},
        [
          _segment(3, places: {1: _with(rating: 4.6), 2: _with(rating: 4.6)}),
        ],
      );
      expect(answer.text, contains('Two places are tied'));
      expect(_bold(answer), ['Cafe 1', 'Cafe 2']);
      expect('4.6 stars'.allMatches(answer.text), hasLength(1));
      expect(answer.text, contains("One other place doesn't have"));
      expect(
        _ask({'metric': 'most_reviews'}, [_segment(3)]).text,
        contains("can't compare these yet"),
      );
    });

    test('RM ranges and price levels are never mixed', () {
      final answer = _ask(
        {'metric': 'cheapest'},
        [
          _segment(
            3,
            places: {
              1: _with(price: (20, 40)),
              2: _with(price: (10, 20)),
              3: _with(level: 'PRICE_LEVEL_FREE'),
            },
          ),
        ],
      );
      expect(_ids(answer), ['place-2']);
      expect(answer.text, contains('about RM10–20'));
      expect(answer.text, contains("doesn't have an RM price range"));
    });

    test('best match keeps the original ranking and separates searches', () {
      final one = _ask({'metric': 'best_match'}, [_segment(10, shown: 10)]);
      expect(_ids(one), ['place-1']);
      expect(one.text, contains('90% Match'));
      final two = _ask(
        {'metric': 'best_match'},
        [_segment(5), _segment(3, first: 6)],
      );
      expect(_ids(two), ['place-1', 'place-6']);
      expect(two.text, contains('ranked separately'));
    });

    test('reasons come from the live search only', () {
      final answer = _ask(
        {
          'intent': 'details',
          'aspect': 'reason',
          'references': [_at(2)],
        },
        [
          _segment(4, places: {2: _with(rating: 4.4, reviews: 80)}),
        ],
      );
      expect(answer.text, contains('ranked 2 of 4'));
      expect(_ids(answer), ['place-2']);
    });

    test('a reason explains the preferred budget', () {
      final json = _results(2, places: {1: _with(price: (20, 40))});
      final answer = _ask(
        {
          'intent': 'details',
          'aspect': 'reason',
          'references': [_at(1)],
        },
        [
          AssistantListSegment(
            RecommendationResponse.fromJson({
              ...json,
              'explanationContext': {
                'version': 1,
                'soft': {'budgetMyr': 30},
                'constraints': {'budgets': <Object>[]},
              },
            }),
          ),
        ],
      );
      expect(
        answer.text,
        contains('partly overlaps with your preferred RM30 budget.'),
      );
    });
  });

  group('wording', () {
    AssistantAnswer compare(
      Map<int, _Place> places, {
      int count = 2,
      List<AssistantListSegment>? segments,
      Map<String, Object>? origin,
    }) => _ask({
      'references': [for (var i = 1; i <= count; i++) _at(i)],
    }, segments ?? [_segment(count, places: places, origin: origin)]);

    test('a question about one batch says so', () {
      final list = [
        _segment(
          10,
          shown: 10,
          places: {
            2: _with(price: (1, 5)),
            7: _with(price: (10, 20)),
            8: _with(price: (30, 40)),
          },
        ),
      ];
      String scoped(String scope) =>
          _ask({'metric': 'cheapest', 'scope': scope}, list).text;
      expect(
        scoped('latest_batch'),
        contains('of the 5 places in your latest batch'),
      );
      expect(scoped('latest_batch'), contains('Cafe 7'));
      expect(scoped('shown'), contains("of the 10 places I've shown you"));
    });

    test('long names are shortened only while they stay clear', () {
      List<String> names(List<String> names) => _bold(
        _ask(
          {'metric': 'overview'},
          [
            _segment(
              names.length,
              places: {
                for (final (i, name) in names.indexed) i + 1: _with(name: name),
              },
            ),
          ],
        ),
      ).take(names.length).toList();
      expect(
        names([
          'Shin Jjajang•Budae Jjigae | Formerly Known As Tsuruhashi',
          'Oiso Korean Restaurant_Nu Sentral Mall',
          'DubuYo @ Nu Sentral',
          'W Cafe Menara Shell - KL Sentral',
        ]),
        [
          'Shin Jjajang•Budae Jjigae',
          'Oiso Korean Restaurant',
          'DubuYo',
          'W Cafe Menara Shell',
        ],
      );
      const kept = [
        'Ken-Chan Curry | NU Sentral',
        'Ken-Chan Curry | Pavilion',
        'Restoran | Ali Maju',
        'Noodle Bar (Non-Halal)',
      ];
      expect(names(kept), kept);
      // The shortened form must not match another full name either.
      expect(names(['Sushi Go | KLCC', 'Sushi Go']), [
        'Sushi Go | KLCC',
        'Sushi Go',
      ]);
    });

    test('cards keep the full name and text in names stays plain', () {
      const name = '**Fake** <b>Grill</b> [link](x) | Mall';
      final answer = _ask(
        {
          'intent': 'details',
          'references': [_at(1)],
        },
        [
          _segment(1, places: {1: _with(name: name)}),
        ],
      );
      expect(_bold(answer), [name]);
      expect(answer.cards.single.item.restaurant.name, name);
    });

    test('missing details and the searched area read naturally', () {
      final answer = compare(
        {1: _with(rating: 4.5, km: 1), 2: _with(reviews: 1200)},
        origin: const {
          'source': 'selected_area',
          'latitude': 3.14,
          'longitude': 101.69,
          'label': 'Federal Territory of Kuala Lumpur',
        },
      );
      expect(answer.text, contains('Google rating: 4.5 stars'));
      expect(answer.text, contains('Google reviews: 1,200'));
      expect('Unavailable'.allMatches(answer.text), hasLength(5));
      expect(answer.text, contains('from Kuala Lumpur.'));
      expect(answer.text, isNot(contains('Federal')));
    });

    test('a large tie stays short', () {
      final answer = _ask(
        {'metric': 'highest_rating'},
        [
          _segment(
            8,
            shown: 8,
            places: {for (var i = 1; i <= 8; i++) i: _with(rating: 4.5)},
          ),
        ],
      );
      expect(_bold(answer), hasLength(5));
      expect(answer.text, contains('and three more'));
      expect(answer.cards, hasLength(5));
    });

    test('a suggestion states only what the details show', () {
      final answer = compare({
        1: _with(rating: 4.7, reviews: 90, price: (10, 20), km: 1),
        2: _with(rating: 4.2, reviews: 900, price: (15, 30), km: 1),
      });
      expect(
        answer.text,
        contains(
          "I'd suggest Cafe 1, based on your preferences. It has the higher "
          'Match, is rated higher and looks cheaper. On the other hand, '
          'Cafe 2 has more reviews.',
        ),
      );
      final three = compare({
        1: _with(rating: 4.7, reviews: 90),
        2: _with(rating: 4.2, reviews: 900),
        3: _with(rating: 4.1, reviews: 50),
      }, count: 3);
      expect(three.text, contains('has the highest rating'));
      expect(three.text, contains('do better on number of reviews'));
    });

    test('overlapping or open price ranges are not called cheaper', () {
      final answer = compare({
        1: _with(rating: 4.7, price: (1, 20)),
        2: _with(rating: 4.2, price: (10, 15)),
      });
      expect(answer.text, contains("I'd suggest Cafe 1"));
      expect(answer.text, isNot(contains('cheaper')));
    });

    test('no suggestion without comparable details or one ranking', () {
      expect(compare({}).text, isNot(contains('suggest')));
      final rated = {
        for (var i = 1; i <= 2; i++) i: _with(rating: 4.0 + i / 10),
      };
      expect(compare(rated).text, contains('suggest'));
      final separate = _ask(
        {
          'references': [_at(1), _at(2)],
        },
        [_segment(1, places: rated), _segment(1, first: 2, places: rated)],
      );
      expect(separate.text, isNot(contains('suggest')));
      expect(separate.text, contains("can't be compared"));
    });
  });

  group('nearest', () {
    const kl = {
      'source': 'selected_area',
      'latitude': 3.14,
      'longitude': 101.69,
      'label': 'Kuala Lumpur',
    };
    // From KL, 1 is nearer; from the user, 2 is nearer.
    final places = {1: _with(km: 0.5, lat: 3.14), 2: _with(km: 8, lat: 3.01)};
    AssistantAnswer nearest(
      String from, {
      AssistantCurrentLocation? location,
      Map<String, Object>? origin = kl,
    }) => _ask(
      {'metric': 'nearest', 'distanceFrom': from},
      [_segment(2, places: places, origin: origin)],
      location: location,
    );

    test('to me uses the current position and shows that distance', () {
      final answer = nearest('user', location: _fix());
      expect(_ids(answer), ['place-2']);
      expect(answer.text, contains('from your current location'));
      expect(answer.cards.single.distanceFromUserKm, closeTo(1.1, 0.05));
    });

    test('to the searched area keeps the search distance', () {
      final answer = nearest('search_area', location: _fix());
      expect(_ids(answer), ['place-1']);
      expect(answer.text, contains('from Kuala Lumpur'));
      expect(answer.cards.single.distanceFromUserKm, isNull);
      expect(
        nearest('unspecified', location: _fix()).text,
        contains('nearest to me'),
      );
    });

    test('a missing, old or inaccurate position is explained', () {
      for (final location in [
        null,
        _fix(accuracy: 5000),
        _fix(age: const Duration(hours: 1)),
      ]) {
        final answer = nearest('user', location: location);
        expect(answer.text, contains("can't get a reliable current location"));
        expect(answer.text, contains('from Kuala Lumpur instead'));
      }
    });
  });

  group('conversation', () {
    test('batches accumulate, then comparisons cover all of them', () async {
      final server = _Server([
        _found(
          _results(12, places: {9: _with(reviews: 700), 2: _with(reviews: 5)}),
          'gen-one',
        ),
        _more(5, 5, 'gen-one'),
        _question({'metric': 'most_reviews'}),
        _more(10, 2, 'gen-one'),
      ]);
      final controller = await _open(server);
      await controller.sendMessage('Recommend food');
      await controller.sendMessage('Show me more option');
      final batch = controller.entries.last;
      expect(
        [for (final card in batch.answerCards) card.item.restaurant.placeId],
        ['place-6', 'place-7', 'place-8', 'place-9', 'place-10'],
      );
      expect(
        batch.answerCards.first.item.relativeCloseness,
        closeTo(0.8, 0.001),
      );
      expect(batch.answerCards.first.provenance?.messageId, 'batch-5');
      await controller.sendMessage('most reviews?');
      expect(
        controller.entries.last.text,
        contains('Cafe 9 has the most reviews'),
      );
      await controller.sendMessage('more');
      expect(controller.entries.last.answerCards, hasLength(2));
      expect(server.turns[1]['client'], {
        'generationId': 'gen-one',
        'searchOrigin': {
          'source': 'gps',
          'latitude': 3.0,
          'longitude': 101.0,
          'label': 'Current location',
        },
      });
    });

    test(
      'a further search continues the list with a separate ranking',
      () async {
        final server = _Server([
          _found(_results(5), 'gen-one'),
          _found(_results(2, first: 6), 'gen-two', additional: 'same_area'),
          _question({
            'references': [_at(1), _at(1, from: 'end')],
          }),
        ]);
        final controller = await _open(server);
        await controller.sendMessage('Recommend food');
        await controller.sendMessage('more');
        expect(controller.entries.last.text, contains('ranked separately'));
        await controller.sendMessage('compare the first and last');
        expect(
          [
            for (final card in controller.entries.last.answerCards)
              card.item.restaurant.placeId,
          ],
          ['place-1', 'place-7'],
        );
        expect(controller.entries.last.text, contains("can't be compared"));
        expect(server.turns.last['client']['generationId'], 'gen-two');
      },
    );

    test(
      'a new search starts a new list; an empty one hides the old',
      () async {
        final controller = await _open(
          _Server([
            _found(_results(3), 'gen-one'),
            _found(_results(2, first: 21), 'gen-two'),
            _question({'metric': 'best_match'}),
            _question({'metric': 'best_match', 'scope': 'previous_search'}),
            {
              'status': 'no_results',
              'recommendation': _results(0),
              'notices': <Object>[],
            },
            _question({'metric': 'best_match'}),
          ]),
        );
        await controller.sendMessage('Recommend food');
        await controller.sendMessage('Korean instead');
        await controller.sendMessage('best?');
        expect(controller.entries.last.text, contains('Cafe 21'));
        await controller.sendMessage('best of my first search?');
        expect(controller.entries.last.text, contains('Cafe 1 '));
        await controller.sendMessage('only 5 stars');
        await controller.sendMessage('best?');
        expect(controller.entries.last.text, contains("didn't find any"));
      },
    );

    test('a search that asks one question answers it first', () async {
      final controller = await _open(
        _Server([
          _found(
            _results(7, places: {1: _with(rating: 4.0), 7: _with(rating: 4.9)}),
            'gen-one',
            focus: 'highest_rating',
            display: {
              'answer': [6],
              'list': [0, 1, 2, 3],
            },
          ),
          {
            'status': 'more_results',
            'more': {
              'positions': [4, 5],
              'generationId': 'gen-one',
              'mainPlaceIds': ['place-5', 'place-6'],
              'alternativePlaceIds': <String>[],
              'mainRanks': [5, 6],
              'alternativeRanks': <int>[],
            },
          },
          _question({'metric': 'best_match'}),
          _question({
            'references': [_at(1), _at(2), _at(1, from: 'end')],
          }),
        ]),
      );
      await controller.sendMessage('best rated near me');
      final answer = controller.entries[controller.entries.length - 2];
      expect(answer.text, contains('of the 7 matches I found: 4.9'));
      expect(answer.answerCards.single.item.restaurant.placeId, 'place-7');
      expect(controller.entries.last.recommendationPositions, [0, 1, 2, 3]);
      await controller.sendMessage('more');
      expect(
        [
          for (final card in controller.entries.last.answerCards)
            card.item.restaurant.placeId,
        ],
        ['place-5', 'place-6'],
      );
      await controller.sendMessage('best of them?');
      expect(
        controller.entries.last.text,
        contains("of the 7 places I've shown you"),
      );
      await controller.sendMessage('compare first, second and last');
      expect(
        [
          for (final card in controller.entries.last.answerCards)
            card.item.restaurant.placeId,
        ],
        ['place-7', 'place-1', 'place-6'],
      );
    });

    test('an answer already in the list does not repeat its card', () async {
      final controller = await _open(
        _Server([
          _found(
            _results(7, places: {2: _with(km: 0.4), 3: _with(km: 2)}),
            'gen-one',
            focus: 'nearest',
            display: {
              'answer': <int>[],
              'list': [0, 1, 2, 3, 4],
            },
          ),
        ]),
      );
      await controller.sendMessage('nearest cafe');
      final answer = controller.entries[controller.entries.length - 2];
      expect(answer.text, contains('Cafe 2 is the closest'));
      expect(answer.text, contains('the location used for this search'));
      expect(answer.answerCards, isEmpty);
    });

    test('a smaller number of options is one batch of that size', () async {
      final controller = await _open(
        _Server([
          _found(_results(12), 'gen-one'),
          _more(5, 2, 'gen-one'),
          _more(7, 3, 'gen-one'),
          _question({'scope': 'latest_batch'}),
          _question({
            'references': [_at(1, batch: 2)],
          }),
          _question({
            'references': [_at(11)],
          }),
        ]),
      );
      await controller.sendMessage('Recommend food');
      await controller.sendMessage('give me 2 more');
      expect(controller.entries.last.answerCards, hasLength(2));
      await controller.sendMessage('3 more');
      List<String> last() => [
        for (final card in controller.entries.last.answerCards)
          card.item.restaurant.placeId,
      ];
      await controller.sendMessage('compare the latest batch');
      expect(last(), ['place-8', 'place-9', 'place-10']);
      await controller.sendMessage('first of batch 2');
      expect(last(), ['place-6']);
      await controller.sendMessage('the 11th');
      expect(controller.entries.last.text, contains('shown 10 restaurants'));
    });

    test('a reopened chat shows the next batch as earlier results', () async {
      final controller = await _open(_Server([_more(5, 5, 'gen-one')]));
      await controller.sendMessage('more');
      final entry = controller.entries.last;
      expect(entry.answerCards, isEmpty);
      final loader = AssistantHistoricalRecommendationLoader(
        entry.historicalRecommendation!,
        (_) => throw UnimplementedError(),
      );
      expect(loader.slots.first.rankLabel, 'Rank #6');
      expect(entry.groupProvenance?.messageId, 'batch-5');
    });

    test('another chat or account never uses an earlier list', () async {
      final server = _Server([
        _found(_results(3), 'gen-one'),
        _question({'metric': 'best_match'}),
      ]);
      final controller = await _open(server);
      await controller.sendMessage('Recommend food');
      await controller.newChat();
      await controller.sendMessage('best?');
      expect(server.turns.last['client'], isEmpty);
      expect(controller.entries.last.text, isNot(contains('Cafe')));
      controller.invalidate();
      expect(await controller.sendMessage('best?'), isFalse);
    });

    test('a reset drops the earlier lists from memory', () async {
      final server = _Server([
        _found(_results(3), 'gen-one'),
        {
          'status': 'clarification',
          'question': 'Your chat preferences are cleared.',
          'issues': <Object>[],
          'conversationReset': true,
        },
        _found(_results(2, first: 21), 'gen-two'),
        _question({'metric': 'best_match', 'scope': 'previous_search'}),
      ]);
      final controller = await _open(server);
      await controller.sendMessage('Recommend food');
      await controller.sendMessage('start over');
      await controller.sendMessage('Recommend food');
      expect(server.turns.last['client'], isEmpty);
      await controller.sendMessage('best of my first search?');
      expect(controller.entries.last.text, isNot(contains('Cafe')));
    });

    test('only a refused request is resent, never an uncertain one', () async {
      for (final kind in AssistantServiceErrorKind.values) {
        if (kind == AssistantServiceErrorKind.invalidRequest) continue;
        final server = _Server([
          AssistantServiceException(kind: kind, message: 'no'),
          _found(_results(2), 'gen-one'),
        ]);
        final controller = await _open(server);
        expect(await controller.sendMessage('Recommend food'), isFalse);
        expect(server.turns, hasLength(1), reason: kind.name);
      }
      // A resend carries the same revision, so the server can save only one.
      const rejected = AssistantServiceException(
        kind: AssistantServiceErrorKind.invalidRequest,
        message: 'no',
      );
      final server = _Server([rejected, rejected]);
      final controller = await _open(server);
      expect(await controller.sendMessage('Recommend food'), isFalse);
      expect(server.turns, hasLength(2));
      expect(
        server.turns.first['expectedRevision'],
        server.turns.last['expectedRevision'],
      );
    });

    test('an older server still works, after one plain resend', () async {
      const rejected = AssistantServiceException(
        kind: AssistantServiceErrorKind.invalidRequest,
        message: 'no',
      );
      final server = _Server([
        rejected,
        _found(_results(2), 'gen-one'),
        _found(_results(2), 'gen-two'),
      ]);
      final controller = await _open(server);
      expect(await controller.sendMessage('Recommend food'), isTrue);
      await controller.sendMessage('Again');
      expect(server.turns, hasLength(3));
      expect(server.turns[1].containsKey('client'), isFalse);
      expect(server.turns[2].containsKey('client'), isFalse);
    });

    test('nearest to me asks for a fresh position when needed', () async {
      var refreshed = 0;
      final controller = await _open(
        _Server([
          _found(_results(2, places: {2: _with(lat: 3.2)}), 'gen-one'),
          _question({'metric': 'nearest', 'distanceFrom': 'user'}),
        ]),
      );
      await controller.sendMessage('Recommend food');
      await controller.sendMessage(
        'nearest to me?',
        location: _fix(age: const Duration(hours: 2)),
        refreshLocation: () async {
          refreshed++;
          return _fix(lat: 3.2);
        },
      );
      expect(refreshed, 1);
      expect(
        controller.entries.last.text,
        contains('Cafe 2 is the closest to you'),
      );
    });
  });

  testWidgets('a direct answer and its list show each card once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: _service(
            _Server([
              _found(
                _results(8, places: {7: _with(rating: 4.9)}),
                'gen-one',
                focus: 'highest_rating',
                display: {
                  'answer': [6],
                  'list': [0, 1, 2, 3],
                },
              ),
            ]),
          ),
          locationLoader: ({required allowPrompt}) async => _fix(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'best rated ramen');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    for (final number in [7, 1, 2, 3, 4]) {
      expect(find.text('Cafe $number'), findsOneWidget);
    }
    for (final number in [5, 6, 8]) {
      expect(find.text('Cafe $number'), findsNothing);
    }
  });

  testWidgets('answers show cards with the stated distance', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = _Server([
      _found(
        _results(2, places: {1: _with(km: 4), 2: _with(km: 5, lat: 3.01)}),
        'gen-one',
      ),
      _question({'metric': 'nearest', 'distanceFrom': 'user'}),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: _service(server),
          locationLoader: ({required allowPrompt}) async => _fix(lat: 3.01),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final message in ['Recommend food', 'nearest to me']) {
      await tester.enterText(find.byType(TextField).first, message);
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Cafe 2 is the closest to you'), findsOneWidget);
    expect(find.textContaining('0.0 km from you'), findsOneWidget);
    expect(server.turns.first['origin']['latitude'], 3.01);
    expect(server.turns.first['client']['currentLocation'], {
      'latitude': 3.01,
      'longitude': 101.0,
    });
  });
}
