/// One sentence explaining how a group recommendation's current Google
/// details fit the group's combined preferences (Phase 4 Group Match
/// tooltip).
///
/// [fit] is the server's `currentFit` card field: coarse codes computed on
/// read with the recommendation pipeline's cuisine, budget and distance rules.
/// It never carries amounts or preference values, and it describes current
/// details rather than the reasons behind the original Match percentage, so
/// every sentence starts with "Based on current details". It is not derived
/// from the Match percentage, and it speaks of the group's combined
/// preferences, never of every member's. Returns null for absent or
/// malformed input (older servers), so no explanation is shown.
String? groupMatchExplanation(Object? fit) {
  if (fit is! Map || fit['basis'] != 'current_details') return null;
  final cuisine = fit['cuisine'];
  final budget = fit['budget'];
  final distance = fit['distance'];
  if (!const {'matched', 'likely', 'unconfirmed', 'none'}.contains(cuisine) ||
      !const {'within', 'possible', 'over', 'unknown'}.contains(budget) ||
      !const {'within', 'beyond', 'unknown'}.contains(distance)) {
    return null;
  }

  final matched = <String>[
    if (cuisine == 'matched') 'cuisines',
    if (budget == 'within') 'budget',
    if (distance == 'within') 'distance',
  ];
  final positive = <String>[
    if (matched.isNotEmpty) "matches your group's preferred ${_list(matched)}",
    if (cuisine == 'likely') "likely matches your group's preferred cuisines",
    if (budget == 'possible') "may fit your group's budget",
  ];
  final negative = <String>[
    if (cuisine == 'unconfirmed')
      "has no confirmed match with your group's preferred cuisines",
    if (budget == 'over') "may exceed your group's budget",
    if (distance == 'beyond') "is beyond your group's preferred distance",
  ];
  if (positive.isEmpty && negative.isEmpty) {
    return "Based on current details, its fit with your group's preferences "
        "can't be confirmed.";
  }
  final clause = positive.isEmpty
      ? _list(negative)
      : negative.isEmpty
      ? _list(positive)
      : '${_list(positive)} but ${_list(negative)}';
  return 'Based on current details, it $clause.';
}

String _list(List<String> parts) => switch (parts.length) {
  1 => parts.single,
  2 => '${parts.first} and ${parts.last}',
  _ => '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}',
};
