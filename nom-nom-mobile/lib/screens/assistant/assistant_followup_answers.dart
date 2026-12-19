import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import '../../models/assistant_models.dart';
import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../utils/recommendation_explanation.dart';
import 'assistant_historical_recommendations.dart';

/// One ranked search, as far as it has been shown. Held in memory only, for
/// as long as the conversation stays open.
class AssistantListSegment {
  AssistantListSegment(
    this.response, {
    this.provenance,
    AssistantFirstDisplay? display,
  }) : items = [...response.mainResults, ...response.alternatives] {
    final first = display == null
        ? List.generate(
            math.min(items.length, assistantRecommendationDisplayLimit),
            (index) => index,
          )
        : [...display.answer, ...display.list];
    if (first.isNotEmpty) batches.add(first);
  }

  final RecommendationResponse response;
  final AssistantRecommendationProvenance? provenance;

  /// Everything the search returned, in its original order.
  final List<RecommendationResultItem> items;

  /// Positions in [items] of each batch shown, in the order they appeared.
  final List<List<int>> batches = [];
}

/// Everything shown for one request: its first search, the later batches, and
/// any further search that continued it.
class AssistantShownList {
  AssistantShownList(this.segments, {this.isPartial = false});
  final List<AssistantListSegment> segments;

  /// Earlier restaurants of this list were shown before the chat was reopened.
  final bool isPartial;

  bool get isEmpty => segments.every((segment) => segment.batches.isEmpty);

  List<AssistantShownItem> get shownItems {
    final result = <AssistantShownItem>[];
    var batch = 0;
    for (final segment in segments) {
      for (final positions in segment.batches) {
        batch++;
        for (final position in positions) {
          result.add(
            AssistantShownItem(segment.items[position], segment, batch),
          );
        }
      }
    }
    return result;
  }
}

class AssistantShownItem {
  const AssistantShownItem(
    this.item,
    this.segment,
    this.batch, {
    this.distanceFromUserKm,
    this.provenance,
  });
  final RecommendationResultItem item;
  final AssistantListSegment segment;
  final int batch;

  /// Set when an answer measured from the user instead of the search origin.
  final double? distanceFromUserKm;

  /// The message this card came from, when not the segment's own.
  final AssistantRecommendationProvenance? provenance;

  String get name => item.restaurant.name ?? 'Unnamed restaurant';

  AssistantShownItem withDistanceFromUser(double km) => AssistantShownItem(
    item,
    segment,
    batch,
    distanceFromUserKm: km,
    provenance: provenance,
  );
}

/// A piece of an answer. Bold is decided here, never read from the text, so a
/// restaurant name or a message cannot change how it is shown.
class AssistantTextPart {
  const AssistantTextPart(this.text, {this.bold = false});
  final String text;
  final bool bold;
}

class AssistantAnswer {
  const AssistantAnswer(this.parts, [this.cards = const []]);
  AssistantAnswer.plain(String text, [this.cards = const []])
    : parts = [AssistantTextPart(text)];

  final List<AssistantTextPart> parts;
  final List<AssistantShownItem> cards;

  String get text => parts.map((part) => part.text).join();

  AssistantAnswer withCards(List<AssistantShownItem> cards) =>
      AssistantAnswer(parts, cards);
}

class _Reply {
  final parts = <AssistantTextPart>[];
  void text(String value) => parts.add(AssistantTextPart(value));
  void bold(String value) => parts.add(AssistantTextPart(value, bold: true));

  /// Names in bold, joined like a sentence.
  void names(List<String> names) {
    for (final (index, name) in names.indexed) {
      if (index > 0) text(index == names.length - 1 ? ' and ' : ', ');
      bold(name);
    }
  }
}

class _Problem implements Exception {
  const _Problem(this.message);
  final String message;
}

/// Answers a question about [searches] (oldest first, the last is current)
/// from details the app already holds. Never changes the ranking.
AssistantAnswer answerAssistantFollowup(
  AssistantFollowup followup,
  List<AssistantShownList> searches, {
  AssistantCurrentLocation? location,
  DateTime? now,
  int turn = 0,
}) {
  try {
    final list = _listFor(followup, searches);
    final items = list.shownItems;
    final selected = _resolve(followup, items, searches);
    final names = AssistantNames([
      for (final search in searches) ...search.shownItems,
    ]);
    final chosen = followup.references.isNotEmpty;
    final answer = followup.isDetails && selected.length == 1
        ? _details(selected.single, followup.wantsReason)
        : answerAssistantMetric(
            followup.metric,
            selected,
            scope: switch (followup.scope) {
              _ when chosen => null,
              AssistantFollowupScope.latestBatch =>
                'the ${_places(selected.length)} in your latest batch',
              AssistantFollowupScope.previousBatch =>
                'the ${_places(selected.length)} in the previous batch',
              AssistantFollowupScope.previousSearch =>
                'the ${_places(selected.length)} from your earlier search',
              AssistantFollowupScope.shown =>
                'the ${_places(selected.length)} I\'ve shown you',
            },
            showAll: chosen,
            distanceFrom: followup.distanceFrom,
            location: location,
            now: now,
            names: names,
            turn: turn,
          );
    if (!list.isPartial) return answer;
    return AssistantAnswer([
      ...answer.parts,
      const AssistantTextPart(
        '\n\nThis covers only your latest search. I showed you the earlier '
        'places before this chat was reopened.',
      ),
    ], answer.cards);
  } on _Problem catch (problem) {
    return AssistantAnswer.plain(problem.message);
  }
}

AssistantShownList _listFor(
  AssistantFollowup followup,
  List<AssistantShownList> searches,
) {
  if (followup.scope == AssistantFollowupScope.previousSearch) {
    return searches
            .take(math.max(0, searches.length - 1))
            .where((list) => !list.isEmpty)
            .lastOrNull ??
        (throw const _Problem(
          'I no longer have the details of an earlier search in this chat. '
          'Would you like me to search again?',
        ));
  }
  final current = searches.lastOrNull;
  if (current == null || current.isEmpty) {
    throw const _Problem(
      'Your last search didn\'t find any restaurants, so I don\'t have a list '
      'to look at yet. Shall we try a different cuisine, budget or area?',
    );
  }
  return current;
}

List<AssistantShownItem> _inBatch(
  List<AssistantShownItem> items,
  String? batch,
) {
  if (batch == null) return items;
  final last = items.last.batch;
  final wanted = switch (batch) {
    'latest' => last,
    'previous' => last - 1,
    _ => int.tryParse(batch),
  };
  return items.where((item) => item.batch == wanted).toList();
}

List<AssistantShownItem> _resolve(
  AssistantFollowup followup,
  List<AssistantShownItem> items,
  List<AssistantShownList> searches,
) {
  final scoped = _inBatch(items, switch (followup.scope) {
    AssistantFollowupScope.latestBatch => 'latest',
    AssistantFollowupScope.previousBatch => 'previous',
    _ => null,
  });
  if (scoped.isEmpty) {
    throw const _Problem(
      'I don\'t see an earlier batch in this list. Which restaurants do you '
      'mean?',
    );
  }
  if (followup.references.isEmpty) return scoped;
  final chosen = <AssistantShownItem>[];
  void add(AssistantShownItem item) {
    if (!chosen.any(
      (other) => other.item.restaurant.placeId == item.item.restaurant.placeId,
    )) {
      chosen.add(item);
    }
  }

  for (final reference in followup.references) {
    if (reference.name case final name?) {
      add(_named(name, scoped, searches));
      continue;
    }
    final pool = reference.batch == null
        ? scoped
        : _inBatch(items, reference.batch);
    if (pool.isEmpty) {
      throw const _Problem(
        'I can\'t find that batch in this list. Which restaurants do you mean?',
      );
    }
    final wanted = reference.count ?? reference.index!;
    if (wanted < 1 || wanted > pool.length) {
      throw _Problem(
        'I\'ve only shown ${pool.length} '
        '${pool.length == 1 ? 'restaurant' : 'restaurants'} there, so I '
        'can\'t find that position. Which one do you mean?',
      );
    }
    if (reference.count != null) {
      (reference.fromEnd ? pool.skip(pool.length - wanted) : pool.take(wanted))
          .forEach(add);
    } else {
      add(pool[reference.fromEnd ? pool.length - wanted : wanted - 1]);
    }
  }
  return chosen;
}

String _normalized(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r"['’]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Edits needed to turn [left] into [right], counting swapped neighbours once.
int _distance(String left, String right) {
  final rows = List.generate(
    left.length + 1,
    (i) =>
        List.generate(right.length + 1, (j) => i == 0 ? j : (j == 0 ? i : 0)),
  );
  for (var i = 1; i <= left.length; i++) {
    for (var j = 1; j <= right.length; j++) {
      final cost = left[i - 1] == right[j - 1] ? 0 : 1;
      rows[i][j] = math.min(
        math.min(rows[i - 1][j], rows[i][j - 1]) + 1,
        rows[i - 1][j - 1] + cost,
      );
      if (i > 1 &&
          j > 1 &&
          left[i - 1] == right[j - 2] &&
          left[i - 2] == right[j - 1]) {
        rows[i][j] = math.min(rows[i][j], rows[i - 2][j - 2] + 1);
      }
    }
  }
  return rows.last.last;
}

bool _similar(String wanted, String actual) {
  final limit = wanted.length >= 8 ? 2 : (wanted.length >= 4 ? 1 : 0);
  return (wanted.length - actual.length).abs() <= limit &&
      _distance(wanted, actual) <= limit;
}

/// Exact names first, then part of a name, then small typing mistakes.
List<AssistantShownItem> _nameMatches(
  String wanted,
  List<AssistantShownItem> items,
) {
  final words = wanted.split(' ');
  final tests = <bool Function(String name)>[
    (name) => name == wanted,
    (name) => ' $name '.contains(' $wanted '),
    (name) => wanted.length > 2 && name.contains(wanted),
    (name) {
      final parts = name.split(' ');
      return words.every((word) => parts.any((part) => _similar(word, part)));
    },
  ];
  for (final test in tests) {
    final matches = items
        .where((item) => test(_normalized(item.name)))
        .toList();
    if (matches.isNotEmpty) return matches;
  }
  return const [];
}

AssistantShownItem _named(
  String name,
  List<AssistantShownItem> items,
  List<AssistantShownList> searches,
) {
  final wanted = _normalized(name);
  var matches = wanted.length < 2
      ? const <AssistantShownItem>[]
      : _nameMatches(wanted, items);
  if (matches.isEmpty && wanted.length >= 2) {
    // An explicit name may belong to an earlier search still in memory.
    for (final list in searches.reversed) {
      matches = _nameMatches(wanted, list.shownItems);
      if (matches.isNotEmpty) break;
    }
  }
  if (matches.length == 1) return matches.single;
  if (matches.isEmpty) {
    throw _Problem(
      'I can\'t find "$name" in the restaurants I\'ve shown you. Which one do '
      'you mean?',
    );
  }
  final places = [
    for (final match in matches.take(4))
      match.item.restaurant.formattedAddress == null
          ? match.name
          : '${match.name} (${match.item.restaurant.formattedAddress})',
  ];
  throw _Problem(
    'More than one restaurant matches "$name": ${places.join('; ')}. Which '
    'position in the list do you mean?',
  );
}

String _joined(Iterable<String> values) {
  final list = values.toList();
  return list.length < 2
      ? list.join()
      : '${list.take(list.length - 1).join(', ')} and ${list.last}';
}

String _places(int count) => '$count ${count == 1 ? 'place' : 'places'}';

String _count(int value, {bool capital = false}) {
  const words = ['zero', 'one', 'two', 'three', 'four', 'five'];
  if (value >= words.length) return '$value';
  final word = words[value];
  return capital ? word[0].toUpperCase() + word.substring(1) : word;
}

String _clean(String name) => name.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Conversational names. A long name loses its branch or tagline only while
/// what is left still means one restaurant among those shown. Cards always
/// keep the full name.
class AssistantNames {
  AssistantNames(List<AssistantShownItem> shown) {
    final full = {
      for (final item in shown) item.item.restaurant.placeId: _clean(item.name),
    };
    final short = full.map((id, name) => MapEntry(id, _shorten(name)));
    for (final MapEntry(key: id, value: name) in full.entries) {
      final candidate = _normalized(short[id]!);
      final unique = full.keys.every(
        (other) =>
            other == id ||
            (_normalized(short[other]!) != candidate &&
                _normalized(full[other]!) != candidate),
      );
      _byId[id] = unique ? short[id]! : name;
    }
  }

  final _byId = <String, String>{};

  String of(AssistantShownItem item) =>
      _byId[item.item.restaurant.placeId] ?? _clean(item.name);

  static final _separator = RegExp(
    r'\s*[|_(\[（【]\s*|\s+[-–—@•]\s+',
    unicode: true,
  );
  static final _important = RegExp(
    r'halal|pork|closed|vegan',
    caseSensitive: false,
  );
  static const _generic = {
    'restaurant',
    'restoran',
    'cafe',
    'kedai',
    'kedai kopi',
    'kopitiam',
    'the',
    'food court',
    'warung',
    'bistro',
  };

  static String _shorten(String name) {
    final match = _separator.firstMatch(name);
    if (match == null || match.start == 0) return name;
    final first = name.substring(0, match.start).trim();
    final rest = name.substring(match.start);
    return first.length < 3 ||
            _important.hasMatch(rest) ||
            _generic.contains(_normalized(first))
        ? name
        : first;
  }
}

/// "Kuala Lumpur" rather than its full administrative name.
String _area(String label) => label.replaceFirst(
  RegExp(r'^(?:Federal Territory of|Wilayah Persekutuan)\s+(?=\S)'),
  '',
);

/// Where a list's own distances are measured from.
String _origin(AssistantShownItem item, {bool justSearched = false}) {
  final origin = item.segment.response.origin;
  if (origin.source == RecommendationOriginSource.gps) {
    return justSearched
        ? 'the location used for this search'
        : 'where you were when you searched';
  }
  final label = origin.label;
  return label == null ? 'the area you searched' : _area(label);
}

String _grouped(int value) =>
    value.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

double? _ringgit(RecommendationMoneyEvidence? money) {
  if (money == null || money.currencyCode != 'MYR') return null;
  final units = switch (money.units) {
    null => 0.0,
    final num value => value.toDouble(),
    final Object value => double.tryParse('$value'),
  };
  return units == null ? null : units + (money.nanos ?? 0) / 1e9;
}

/// A comparable value: smaller keys are better. [line] stands on its own,
/// [value] completes a sentence.
typedef _Measure = ({List<double> key, String line, String value});

_Measure? _reviews(AssistantShownItem item) {
  final count = item.item.restaurant.userRatingCount;
  if (count == null) return null;
  final label = _grouped(count);
  return (
    key: [-count.toDouble()],
    line: 'Google reviews: $label',
    value: '$label Google ${count == 1 ? 'review' : 'reviews'}',
  );
}

_Measure? _rating(AssistantShownItem item) {
  final rating = item.item.restaurant.rating;
  if (rating == null) return null;
  final label = '${rating.toStringAsFixed(1)} stars';
  return (key: [-rating], line: 'Google rating: $label', value: label);
}

_Measure? _rmPrice(AssistantShownItem item) {
  final range = item.item.restaurant.priceRange;
  final start = _ringgit(range?.startPrice);
  final end = _ringgit(range?.endPrice);
  if (start == null) return null;
  String amount(double value) =>
      value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2);
  final label = end == null
      ? 'from RM${amount(start)}'
      : 'RM${amount(start)}–${amount(end)}';
  return (
    key: [start, end ?? double.maxFinite],
    line: 'Estimated price: $label',
    value: end == null ? label : 'about $label',
  );
}

const _priceLevels = {
  'PRICE_LEVEL_FREE': 'free',
  'PRICE_LEVEL_INEXPENSIVE': 'inexpensive',
  'PRICE_LEVEL_MODERATE': 'moderate',
  'PRICE_LEVEL_EXPENSIVE': 'expensive',
  'PRICE_LEVEL_VERY_EXPENSIVE': 'very expensive',
};

_Measure? _levelPrice(AssistantShownItem item) {
  final level = _priceLevels.keys.toList().indexOf(
    item.item.restaurant.priceLevel ?? '',
  );
  if (level < 0) return null;
  final label = _priceLevels.values.elementAt(level);
  return (
    key: [level.toDouble()],
    line: 'Google price level: $label',
    value: 'a Google price level of "$label"',
  );
}

/// Straight-line distance from where the search looked.
_Measure? _searchDistance(AssistantShownItem item, String origin) {
  final km = item.item.distanceKm;
  if (km == null) return null;
  final label = '${km.toStringAsFixed(1)} km';
  return (
    key: [(km * 10).roundToDouble()],
    line: 'Distance: $label',
    value: '$label in a straight line from $origin',
  );
}

int _compare(_Measure left, _Measure right) {
  for (var i = 0; i < left.key.length; i++) {
    final order = left.key[i].compareTo(right.key[i]);
    if (order != 0) return order;
  }
  return 0;
}

/// [items] that can be measured, best first.
List<(AssistantShownItem, _Measure)> _measured(
  List<AssistantShownItem> items,
  _Measure? Function(AssistantShownItem item) measure,
) => [
  for (final item in items)
    if (measure(item) case final value?) (item, value),
]..sort((left, right) => _compare(left.$2, right.$2));

List<(AssistantShownItem, _Measure)> _winners(
  List<(AssistantShownItem, _Measure)> measured,
) => [
  for (final entry in measured)
    if (_compare(entry.$2, measured.first.$2) == 0) entry,
];

bool _useRinggit(List<AssistantShownItem> items) {
  final ringgit = items.where((item) => _rmPrice(item) != null).length;
  final levels = items.where((item) => _levelPrice(item) != null).length;
  return ringgit >= 2 || (levels < 2 && ringgit > 0);
}

/// Answers one [metric] for [items]. Used for lists already shown and for a
/// new search that asked a single question. [scope] says what was compared;
/// it is null when the user named the restaurants.
AssistantAnswer answerAssistantMetric(
  AssistantMetric metric,
  List<AssistantShownItem> items, {
  String? scope,
  bool showAll = false,
  AssistantDistanceFrom distanceFrom = AssistantDistanceFrom.unspecified,
  AssistantCurrentLocation? location,
  DateTime? now,
  bool justSearched = false,
  AssistantNames? names,
  int turn = 0,
}) {
  final shortNames = names ?? AssistantNames(items);
  final answer = _MetricAnswer(
    items,
    scope ?? (items.length == 2 ? 'the two' : 'these ${_places(items.length)}'),
    shortNames,
    showAll && items.length <= assistantRecommendationDisplayLimit,
    turn,
  );
  switch (metric) {
    case AssistantMetric.mostReviews:
      return answer.build(
        _reviews,
        openings: const ['Here\'s a popular pick! ', ''],
        claim: (value) => ' has the most reviews of $value',
        tie: 'for the most reviews',
        missingOne: 'doesn\'t have a review count',
        missingMany: 'don\'t have a review count',
      );
    case AssistantMetric.highestRating:
      return answer.build(
        _rating,
        claim: (value) => ' stands out with the highest rating of $value',
        tie: 'for the highest rating',
        missingOne: 'doesn\'t have a Google rating',
        missingMany: 'don\'t have a Google rating',
      );
    case AssistantMetric.cheapest:
      final ringgit = _useRinggit(items);
      return answer.build(
        ringgit ? _rmPrice : _levelPrice,
        openings: const ['Looking to spend a little less? ', ''],
        claim: (value) => ' looks like the most affordable of $value',
        tie: 'as the most affordable',
        missingOne: ringgit
            ? 'doesn\'t have an RM price range'
            : 'doesn\'t have a price',
        missingMany: ringgit
            ? 'don\'t have an RM price range'
            : 'don\'t have a price',
      );
    case AssistantMetric.nearest:
      return _nearest(answer, distanceFrom, location, now, justSearched);
    case AssistantMetric.bestMatch:
      return _bestMatch(answer);
    case AssistantMetric.overview:
      return _overview(answer);
  }
}

class _MetricAnswer {
  const _MetricAnswer(
    this.items,
    this.scope,
    this.names,
    this.showAll,
    this.turn,
  );
  final List<AssistantShownItem> items;
  final String scope;
  final AssistantNames names;

  /// The user named a few restaurants, so every one gets a line and a card.
  final bool showAll;
  final int turn;

  String name(AssistantShownItem item) => names.of(item);

  List<AssistantShownItem> cards(Iterable<AssistantShownItem> best) =>
      showAll ? items : best.take(assistantRecommendationDisplayLimit).toList();

  AssistantAnswer build(
    _Measure? Function(AssistantShownItem item) measure, {
    List<AssistantShownItem>? from,
    List<String> openings = const [''],
    required String Function(String scope) claim,
    required String tie,
    required String missingOne,
    required String missingMany,
    String? before,
    String? after,
  }) {
    final pool = from ?? items;
    final measured = _measured(pool, measure);
    final reply = _Reply();
    if (before != null) reply.text('$before ');
    if (measured.isEmpty) {
      reply.text(
        pool.length == 1
            ? 'I can\'t check that yet, because this place $missingOne.'
            : 'I can\'t compare these yet, because they $missingMany.',
      );
      return AssistantAnswer(reply.parts, showAll ? pool : const []);
    }
    final best = _winners(measured);
    final value = best.first.$2;
    if (measured.length == 1 && pool.length > 1) {
      reply
        ..text('Only ')
        ..bold(name(best.single.$1))
        ..text(
          ' has this information (${value.value}), so I can\'t compare '
          '${pool.length == 2 ? 'both' : 'them all'} yet.',
        );
      return AssistantAnswer(reply.parts, showAll ? pool : [best.single.$1]);
    }
    if (best.length == 1) {
      if (before == null) reply.text(openings[turn % openings.length]);
      reply.bold(name(best.single.$1));
      reply.text(
        pool.length == 1
            ? ': ${value.value}.'
            : '${claim(scope)}: ${value.value}.',
      );
    } else {
      reply.text(
        best.length == pool.length && best.length == 2
            ? 'It\'s a tie! Both are level $tie:'
            : '${_count(best.length, capital: true)} places are tied $tie of $scope:',
      );
      const limit = assistantRecommendationDisplayLimit;
      for (final (item, _) in best.take(limit)) {
        reply
          ..text('\n• ')
          ..bold(name(item));
      }
      if (best.length > limit) {
        reply.text('\n• and ${_count(best.length - limit)} more');
      }
      reply.text(
        '\n\n${value.line}${value.line.startsWith('Distance') ? '' : ' each'}.',
      );
    }
    if (showAll && measured.length > best.length) {
      reply.text('\n');
      for (final (item, other) in measured.skip(best.length)) {
        reply
          ..text('\n• ')
          ..bold(name(item))
          ..text(': ${other.value}');
      }
    }
    final missing = pool.length - measured.length;
    if (missing > 0) {
      reply.text(
        missing == 1
            ? '\n\nOne other place $missingOne, so I\'ve left it out.'
            : '\n\n${_count(missing, capital: true)} others $missingMany, so '
                  'I\'ve left them out.',
      );
    }
    if (after != null) reply.text('\n\n$after');
    final winners = best.map((entry) => entry.$1);
    return AssistantAnswer(
      reply.parts,
      showAll
          ? pool
          : winners.take(assistantRecommendationDisplayLimit).toList(),
    );
  }
}

AssistantAnswer _nearest(
  _MetricAnswer answer,
  AssistantDistanceFrom distanceFrom,
  AssistantCurrentLocation? location,
  DateTime? now,
  bool justSearched,
) {
  final items = answer.items;
  final origin = items.first.segment.response.origin;
  final fromGps = origin.source == RecommendationOriginSource.gps;
  final area = _origin(items.first, justSearched: justSearched);
  // A named area stays the reference point unless the user means themselves.
  // A search made just now has already measured from where it looked.
  final useUser =
      !justSearched &&
      (distanceFrom == AssistantDistanceFrom.user ||
          (distanceFrom == AssistantDistanceFrom.unspecified && fromGps));
  AssistantAnswer fromSearch({String? before, String? after}) => answer.build(
    (item) => _searchDistance(item, area),
    claim: (scope) => ' is the closest of $scope',
    tie: 'as the closest',
    missingOne: 'doesn\'t have a distance',
    missingMany: 'don\'t have a distance',
    before: before,
    after: after,
  );

  if (!useUser) {
    return fromSearch(
      after: distanceFrom == AssistantDistanceFrom.unspecified && !fromGps
          ? 'Want it from where you are now? Just ask "which is nearest to '
                'me?"'
          : null,
    );
  }
  if (location == null || !location.isReliableAt(now ?? DateTime.now())) {
    return fromSearch(
      before:
          'I can\'t get a reliable current location right now, so I measured '
          'from $area instead.',
    );
  }
  final measured = [
    for (final item in items)
      item.withDistanceFromUser(
        Geolocator.distanceBetween(
              location.latitude,
              location.longitude,
              item.item.restaurant.latitude,
              item.item.restaurant.longitude,
            ) /
            1000,
      ),
  ];
  return answer.build(
    (item) {
      final label = '${item.distanceFromUserKm!.toStringAsFixed(1)} km';
      return (
        key: [(item.distanceFromUserKm! * 10).roundToDouble()],
        line: 'Distance: $label from you, in a straight line',
        value: '$label in a straight line from your current location',
      );
    },
    from: measured,
    claim: (scope) => ' is the closest to you of $scope',
    tie: 'as the closest to you',
    missingOne: 'doesn\'t have a distance',
    missingMany: 'don\'t have a distance',
  );
}

int? _percent(AssistantShownItem item) {
  final score = item.item.relativeCloseness;
  return score == null ? null : (score * 100).round();
}

String _match(AssistantShownItem item) {
  final percent = _percent(item);
  return percent == null ? '' : ' ($percent% Match)';
}

/// The best of each separately ranked search, in its original TOPSIS order.
List<AssistantShownItem> _bestOfEachSearch(List<AssistantShownItem> items) {
  final best = <AssistantShownItem>[];
  for (final segment in {for (final item in items) item.segment}) {
    final ranked =
        items
            .where(
              (item) => item.segment == segment && item.item.topsisRank != null,
            )
            .toList()
          ..sort((a, b) => a.item.topsisRank!.compareTo(b.item.topsisRank!));
    if (ranked.isNotEmpty) best.add(ranked.first);
  }
  return best;
}

/// The original TOPSIS order. Separately ranked searches are never compared.
AssistantAnswer _bestMatch(_MetricAnswer answer) {
  final best = _bestOfEachSearch(answer.items);
  final reply = _Reply();
  if (best.isEmpty) {
    reply.text(
      'These places weren\'t ranked, so I can\'t say which one suits you best.',
    );
    return AssistantAnswer(reply.parts, answer.cards(const []));
  }
  if (best.length == 1) {
    final percent = _percent(best.single);
    reply
      ..text(const ['I think you\'ll like this one! ', ''][answer.turn % 2])
      ..bold(answer.name(best.single))
      ..text(
        ' is your best match of ${answer.scope}'
        '${percent == null ? '' : ', with a $percent% Match'}.',
      );
    return AssistantAnswer(reply.parts, answer.cards(best));
  }
  reply.text('Here\'s the best match from each search:');
  for (final (index, item) in best.indexed) {
    reply
      ..text('\n• ${index == 0 ? 'First search' : 'Search ${index + 1}'}: ')
      ..bold(answer.name(item))
      ..text(_match(item));
  }
  reply.text(
    '\n\nThose searches were ranked separately, so their Match scores can\'t '
    'be compared with each other.',
  );
  return AssistantAnswer(reply.parts, answer.cards(best));
}

/// One restaurant as short lines, with gaps stated.
void _writeFacts(
  _Reply reply,
  AssistantShownItem item, {
  String? distanceOrigin,
}) {
  final price = _rmPrice(item) ?? _levelPrice(item);
  final distance = _searchDistance(item, '')?.line;
  final percent = _percent(item);
  for (final line in [
    _rating(item)?.line ?? 'Google rating: Unavailable',
    _reviews(item)?.line ?? 'Google reviews: Unavailable',
    price?.line ?? 'Estimated price: Unavailable',
    distance == null
        ? 'Distance: Unavailable'
        : '$distance${distanceOrigin == null ? '' : ' from $distanceOrigin'}',
    if (percent != null) 'Match: $percent%',
  ]) {
    reply.text('\n• $line');
  }
}

AssistantAnswer _overview(_MetricAnswer answer) {
  final items = answer.items;
  final reply = _Reply();
  final separate = {for (final item in items) item.segment}.length > 1;
  if (items.length <= assistantRecommendationDisplayLimit) {
    reply.text(switch (items.length) {
      1 => 'Here\'s what I have on this one:',
      2 => const [
        'Let\'s take a closer look at both.',
        'Sure! Here\'s how the two compare.',
      ][answer.turn % 2],
      _ => 'Let\'s take a closer look at these ${_count(items.length)}.',
    });
    final origins = {for (final item in items) _origin(item)};
    for (final item in items) {
      reply
        ..text('\n\n')
        ..bold(answer.name(item));
      _writeFacts(
        reply,
        item,
        distanceOrigin: origins.length > 1 ? _origin(item) : null,
      );
    }
    if (origins.length == 1 && items.any((i) => i.item.distanceKm != null)) {
      reply.text(
        '\n\nDistances are in a straight line from ${origins.single}.',
      );
    }
    if (separate) {
      reply.text(
        '\n\nSome of these came from a separate search, so their Match scores '
        'can\'t be compared with each other.',
      );
    } else {
      _writeSuggestion(reply, answer);
    }
    return AssistantAnswer(reply.parts, items);
  }
  final cards = <AssistantShownItem>[];
  void add(Iterable<AssistantShownItem> found) {
    for (final item in found) {
      if (!cards.contains(item) &&
          cards.length < assistantRecommendationDisplayLimit) {
        cards.add(item);
      }
    }
  }

  reply.text('Here\'s a quick look at ${answer.scope}:');
  final best = _bestOfEachSearch(items);
  for (final (index, item) in best.indexed) {
    reply
      ..text(
        '\n• Best match${best.length == 1 ? '' : ', search ${index + 1}'}: ',
      )
      ..bold(answer.name(item))
      ..text(_match(item));
  }
  add(best);
  final gaps = <String>[];
  for (final (title, measure, gap) in [
    ('Highest rating', _rating, 'a rating'),
    ('Most reviews', _reviews, 'a review count'),
    (
      'Most affordable',
      _useRinggit(items) ? _rmPrice : _levelPrice,
      _useRinggit(items) ? 'an RM price range' : 'a price',
    ),
  ]) {
    final measured = _measured(items, measure);
    if (measured.length < items.length) {
      gaps.add('${items.length - measured.length} without $gap');
    }
    reply.text('\n• $title: ');
    if (measured.isEmpty) {
      reply.text('Unavailable');
      continue;
    }
    final winners = _winners(measured);
    if (winners.length <= 2) {
      reply.names([for (final (item, _) in winners) answer.name(item)]);
    } else {
      reply.text('${_count(winners.length, capital: true)} places tied');
    }
    reply.text(' (${winners.first.$2.value})');
    add(winners.map((entry) => entry.$1));
  }
  if (gaps.isNotEmpty) {
    reply.text('\n\nLeft out where details are missing: ${_joined(gaps)}.');
  }
  if (best.length > 1) {
    reply.text(
      '\n\nThose searches were ranked separately, so their Match scores can\'t '
      'be compared with each other.',
    );
  }
  return AssistantAnswer(reply.parts, cards);
}

/// True when [item] beats [other], false when it does not, null when the two
/// cannot be compared.
typedef _Better =
    bool? Function(AssistantShownItem item, AssistantShownItem other);

_Better _betterBy(_Measure? Function(AssistantShownItem item) measure) =>
    (item, other) {
      final left = measure(item);
      final right = measure(other);
      return left == null || right == null ? null : _compare(left, right) < 0;
    };

/// Only when the whole range is lower: RM1–20 does not beat RM10–15.
bool? _cheaper(AssistantShownItem item, AssistantShownItem other) {
  final left = _rmPrice(item)?.key;
  final right = _rmPrice(other)?.key;
  if (left != null && right != null) {
    if (left[1] == double.maxFinite || right[1] == double.maxFinite) {
      return null;
    }
    return left[0] <= right[0] &&
        left[1] <= right[1] &&
        (left[0] < right[0] || left[1] < right[1]);
  }
  return left != null || right != null
      ? null
      : _betterBy(_levelPrice)(item, other);
}

/// A suggestion in Nom Nom's own ranking order, with only the advantages the
/// details show, and what the others do better. Says nothing when the ranking
/// does not clearly separate them.
void _writeSuggestion(_Reply reply, _MetricAnswer answer) {
  final items = answer.items;
  if (items.length < 2 ||
      items.any((i) => i.item.topsisRank == null || _percent(i) == null)) {
    return;
  }
  final ranked = [...items]
    ..sort((a, b) => a.item.topsisRank!.compareTo(b.item.topsisRank!));
  final best = ranked.first;
  final others = ranked.skip(1).toList();
  if (_percent(best)! <= _percent(others.first)! ||
      // Listed after the main results because its price is uncertain.
      (best.item.budgetGroup == 'alternative' &&
          others.any((item) => item.item.budgetGroup != 'alternative'))) {
    return;
  }
  final two = others.length == 1;
  final checks = <(String, String, String, _Better)>[
    ('is rated higher', 'has the highest rating', 'rating', _betterBy(_rating)),
    (
      'has more reviews',
      'has the most reviews',
      'number of reviews',
      _betterBy(_reviews),
    ),
    (
      'is closer',
      'is the closest',
      'distance',
      _betterBy((item) => _searchDistance(item, '')),
    ),
    ('looks cheaper', 'looks the cheapest', 'price', _cheaper),
  ];
  final strengths = <String>[];
  final weaknesses = <String>[];
  var compared = 0;
  for (final (pair, group, topic, better) in checks) {
    final results = [for (final other in others) better(best, other)];
    if (results.contains(null)) continue;
    compared++;
    if (results.every((result) => result!)) {
      strengths.add(two ? pair : group);
    } else if (others.any((other) => better(other, best)!)) {
      weaknesses.add(two ? pair : topic);
    }
  }
  if (compared == 0) return;
  reply
    ..text('\n\nI\'d suggest ')
    ..bold(answer.name(best))
    ..text(
      ', based on your preferences. It '
      '${_joined([two ? 'has the higher Match' : 'has the highest Match', ...strengths])}.',
    );
  if (weaknesses.isEmpty) return;
  if (two) {
    reply
      ..text(' On the other hand, ')
      ..bold(answer.name(others.single))
      ..text(' ${_joined(weaknesses)}.');
  } else {
    reply.text(' Others here do better on ${_joined(weaknesses)}.');
  }
}

AssistantAnswer _details(AssistantShownItem item, bool reason) {
  final name = _clean(item.name);
  final reply = _Reply();
  if (!reason) {
    reply
      ..text('Here\'s what I have on ')
      ..bold(name)
      ..text(':');
    _writeFacts(reply, item, distanceOrigin: _origin(item));
    final address = item.item.restaurant.formattedAddress;
    if (address != null) reply.text('\n• Address: ${_clean(address)}');
    return AssistantAnswer(reply.parts, [item]);
  }
  final reasons = formatRecommendationReasons(
    RecommendationExplanationContext(
      item.item,
      effectiveContext: item.segment.response.explanationContext,
      explainSoftBudget: true,
    ),
  );
  final rank = item.item.topsisRank;
  final total = item.segment.items.length;
  reply
    ..text('Here\'s why I picked ')
    ..bold(name)
    ..text(' for you:\n\n${reasons.detailed}');
  if (rank != null && total >= 2) {
    reply.text(
      '\n\nIt ranked $rank of $total for your preferences${_match(item)}.',
    );
  }
  return AssistantAnswer(reply.parts, [item]);
}
