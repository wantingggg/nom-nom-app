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

class AssistantAnswer {
  const AssistantAnswer(this.text, [this.cards = const []]);
  final String text;
  final List<AssistantShownItem> cards;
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
}) {
  try {
    final list = _listFor(followup, searches);
    final items = list.shownItems;
    final selected = _resolve(followup, items, searches);
    final answer = followup.isDetails && selected.length == 1
        ? _details(selected.single, followup.wantsReason)
        : answerAssistantMetric(
            followup.metric,
            selected,
            subject: followup.references.isEmpty && selected.length > 1
                ? 'Of the ${selected.length} restaurants I\'ve shown you'
                : null,
            showAll: followup.references.isNotEmpty,
            distanceFrom: followup.distanceFrom,
            location: location,
            now: now,
          );
    if (!list.isPartial) return answer;
    return AssistantAnswer(
      '${answer.text}\n\nThis covers only the latest search. The earlier '
      'restaurants were shown before this chat was reopened.',
      answer.cards,
    );
  } on _Problem catch (problem) {
    return AssistantAnswer(problem.message);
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
      'Your last search didn\'t find any restaurants, so there\'s no list to '
      'use. Would you like to change the cuisine, budget or area?',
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
      'There isn\'t an earlier batch in this list. Which restaurants do you '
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
        'I\'ve shown ${pool.length} '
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

String _joined(Iterable<String> names) {
  final list = names.toList();
  return list.length < 2
      ? list.join()
      : '${list.take(list.length - 1).join(', ')} and ${list.last}';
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

/// A comparable value: smaller keys are better.
typedef _Measure = ({List<double> key, String label});

_Measure? _reviews(AssistantShownItem item) {
  final count = item.item.restaurant.userRatingCount;
  return count == null
      ? null
      : (
          key: [-count.toDouble()],
          label:
              '${_grouped(count)} Google ${count == 1 ? 'review' : 'reviews'}',
        );
}

_Measure? _rating(AssistantShownItem item) {
  final rating = item.item.restaurant.rating;
  return rating == null
      ? null
      : (key: [-rating], label: 'rated ${rating.toStringAsFixed(1)} on Google');
}

_Measure? _rmPrice(AssistantShownItem item) {
  final range = item.item.restaurant.priceRange;
  final start = _ringgit(range?.startPrice);
  final end = _ringgit(range?.endPrice);
  if (start == null) return null;
  String amount(double value) =>
      value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2);
  return (
    key: [start, end ?? double.maxFinite],
    label: end == null
        ? 'from about RM${amount(start)}'
        : 'about RM${amount(start)}–${amount(end)}',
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
  return level < 0
      ? null
      : (
          key: [level.toDouble()],
          label: 'Google price level: ${_priceLevels.values.elementAt(level)}',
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
/// new search that asked a single question.
AssistantAnswer answerAssistantMetric(
  AssistantMetric metric,
  List<AssistantShownItem> items, {
  String? subject,
  bool showAll = false,
  AssistantDistanceFrom distanceFrom = AssistantDistanceFrom.unspecified,
  AssistantCurrentLocation? location,
  DateTime? now,
  bool justSearched = false,
}) {
  const limit = assistantRecommendationDisplayLimit;
  final cardsFor = showAll && items.length <= limit ? items : null;

  AssistantAnswer answer(
    List<AssistantShownItem> pool,
    _Measure? Function(AssistantShownItem item) measure, {
    required String claim,
    required String unavailable,
    String note = '',
  }) {
    final measured = _measured(pool, measure);
    if (measured.isEmpty) {
      return AssistantAnswer(
        'I can\'t tell, because $unavailable for any of them.',
        cardsFor == null ? const [] : pool,
      );
    }
    if (measured.length == 1 && pool.length > 1) {
      final (item, value) = measured.single;
      return AssistantAnswer(
        'Only ${item.name} has this information (${value.label}), so I can\'t '
        'compare them.',
        cardsFor == null ? [item] : pool,
      );
    }
    final best = _winners(measured);
    final names = _joined(best.map((entry) => entry.$1.name));
    final lead = subject == null ? '' : '$subject, ';
    final label = best.first.$2.label;
    final text = StringBuffer(
      best.length == 1
          ? '$lead$names $claim ($label).'
          : '$lead$names are tied ($label).',
    );
    if (cardsFor != null && measured.length > best.length) {
      text.write(
        ' ${_joined([for (final (item, value) in measured.skip(best.length)) '${item.name}: ${value.label}'])}.',
      );
    }
    final missing = pool.where(
      (item) => !measured.any((entry) => entry.$1 == item),
    );
    if (missing.isNotEmpty) {
      text.write(
        missing.length <= 3
            ? ' I couldn\'t include ${_joined(missing.map((item) => item.name))}, because $unavailable.'
            : ' I couldn\'t include ${missing.length} of them, because $unavailable.',
      );
    }
    if (note.isNotEmpty) text.write(' $note');
    return AssistantAnswer(
      text.toString(),
      cardsFor == null
          ? [for (final (item, _) in best.take(limit)) item]
          : pool,
    );
  }

  switch (metric) {
    case AssistantMetric.mostReviews:
      return answer(
        items,
        _reviews,
        claim: 'has the most reviews',
        unavailable: 'Google has no review count',
      );
    case AssistantMetric.highestRating:
      return answer(
        items,
        _rating,
        claim: 'has the highest rating',
        unavailable: 'Google has no rating',
      );
    case AssistantMetric.cheapest:
      final ringgit = _useRinggit(items);
      return answer(
        items,
        ringgit ? _rmPrice : _levelPrice,
        claim: 'looks the cheapest',
        unavailable: ringgit
            ? 'Google has no RM price range'
            : 'Google has no price information',
      );
    case AssistantMetric.nearest:
      return _nearest(items, distanceFrom, location, now, justSearched, answer);
    case AssistantMetric.bestMatch:
      return _bestMatch(items, subject, cardsFor);
    case AssistantMetric.overview:
      return _overview(items, subject, limit);
  }
}

AssistantAnswer _nearest(
  List<AssistantShownItem> items,
  AssistantDistanceFrom distanceFrom,
  AssistantCurrentLocation? location,
  DateTime? now,
  bool justSearched,
  AssistantAnswer Function(
    List<AssistantShownItem> pool,
    _Measure? Function(AssistantShownItem item) measure, {
    required String claim,
    required String unavailable,
    String note,
  })
  answer,
) {
  const unavailable = 'the distance is unavailable';
  final origin = items.first.segment.response.origin;
  final fromGps = origin.source == RecommendationOriginSource.gps;
  final area = fromGps
      ? (justSearched
            ? 'the location used for this search'
            : 'where you were when you searched')
      : (origin.label ?? 'the area you searched');
  // A named area stays the reference point unless the user means themselves.
  // A search made just now has already measured from where it looked.
  final useUser =
      !justSearched &&
      (distanceFrom == AssistantDistanceFrom.user ||
          (distanceFrom == AssistantDistanceFrom.unspecified && fromGps));
  _Measure? fromSearch(AssistantShownItem item) {
    final km = item.item.distanceKm;
    return km == null
        ? null
        : (
            key: [(km * 10).roundToDouble()],
            label: '${km.toStringAsFixed(1)} km in a straight line from $area',
          );
  }

  if (!useUser) {
    return answer(
      items,
      fromSearch,
      claim: 'is the nearest',
      unavailable: unavailable,
      note: distanceFrom == AssistantDistanceFrom.unspecified && !fromGps
          ? 'Ask "which is nearest to me?" to measure from your current '
                'location.'
          : '',
    );
  }
  if (location == null || !location.isReliableAt(now ?? DateTime.now())) {
    final alternative = answer(
      items,
      fromSearch,
      claim: 'is the nearest',
      unavailable: unavailable,
    );
    return AssistantAnswer(
      'I can\'t get a reliable current location, so I can\'t measure from '
      'where you are now. From $area instead: ${alternative.text}',
      alternative.cards,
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
  return answer(
    measured,
    (item) => (
      key: [(item.distanceFromUserKm! * 10).roundToDouble()],
      label:
          '${item.distanceFromUserKm!.toStringAsFixed(1)} km in a straight '
          'line from your current location',
    ),
    claim: 'is the nearest to you',
    unavailable: unavailable,
  );
}

String _match(AssistantShownItem item) {
  final score = item.item.relativeCloseness;
  return score == null ? '' : ' (${(score * 100).round()}% Match)';
}

/// The original TOPSIS order. Separately ranked searches are never compared.
AssistantAnswer _bestMatch(
  List<AssistantShownItem> items,
  String? subject,
  List<AssistantShownItem>? cards,
) {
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
  if (best.isEmpty) {
    return AssistantAnswer(
      'These restaurants weren\'t ranked, so I can\'t say which matches best.',
      cards ?? const [],
    );
  }
  if (best.length == 1) {
    return AssistantAnswer(
      '${subject == null ? '' : '$subject, '}${best.single.name} is the best '
      'match for your preferences${_match(best.single)}.',
      cards ?? best,
    );
  }
  return AssistantAnswer(
    '${_joined([for (final (index, item) in best.indexed) '${item.name} is the best match ${index == 0 ? 'in the first search' : 'in the separate search ${index + 1}'}${_match(item)}'])}. '
    'Those searches were ranked separately, so their Match scores can\'t be '
    'compared with each other.',
    cards ?? best.take(assistantRecommendationDisplayLimit).toList(),
  );
}

String _facts(AssistantShownItem item) {
  final values = [
    _rating(item)?.label,
    _reviews(item)?.label,
    (_rmPrice(item) ?? _levelPrice(item))?.label,
    if (item.item.distanceKm case final km?)
      '${km.toStringAsFixed(1)} km from '
          '${item.segment.response.origin.source == RecommendationOriginSource.gps ? 'where you searched' : item.segment.response.origin.label ?? 'the area you searched'}',
    if (item.item.relativeCloseness case final score?)
      '${(score * 100).round()}% Match',
  ].nonNulls;
  return values.isEmpty ? 'no details available' : values.join(', ');
}

AssistantAnswer _overview(
  List<AssistantShownItem> items,
  String? subject,
  int limit,
) {
  final separate = {for (final item in items) item.segment}.length > 1
      ? '\n\nSome came from a separate search, so their Match scores can\'t '
            'be compared with each other.'
      : '';
  if (items.length <= limit) {
    return AssistantAnswer(
      'Here\'s how they compare:\n'
      '${items.map((item) => '• ${item.name}: ${_facts(item)}').join('\n')}'
      '$separate',
      items,
    );
  }
  final lines = <String>[];
  final cards = <AssistantShownItem>[];
  for (final (title, metric) in const [
    ('Best match', AssistantMetric.bestMatch),
    ('Highest rating', AssistantMetric.highestRating),
    ('Most reviews', AssistantMetric.mostReviews),
    ('Cheapest', AssistantMetric.cheapest),
  ]) {
    final result = answerAssistantMetric(metric, items);
    lines.add('• $title: ${result.text}');
    for (final card in result.cards) {
      if (!cards.contains(card) && cards.length < limit) cards.add(card);
    }
  }
  return AssistantAnswer(
    '${subject ?? 'Of these ${items.length} restaurants'}:\n${lines.join('\n')}',
    cards,
  );
}

AssistantAnswer _details(AssistantShownItem item, bool reason) {
  final reasons = formatRecommendationReasons(
    RecommendationExplanationContext(
      item.item,
      effectiveContext: item.segment.response.explanationContext,
    ),
  );
  final rank = item.item.topsisRank;
  final total = item.segment.items.length;
  final ranking = rank == null || total < 2
      ? ''
      : ' Nom Nom ranked it $rank of $total for your preferences'
            '${_match(item)}.';
  return AssistantAnswer(
    reason
        ? 'I recommended ${item.name} for these reasons. '
              '${reasons.detailed}$ranking'
        : '${item.name}: ${_facts(item)}.'
              '${item.item.restaurant.formattedAddress == null ? '' : '\nAddress: ${item.item.restaurant.formattedAddress}'}',
    [item],
  );
}
