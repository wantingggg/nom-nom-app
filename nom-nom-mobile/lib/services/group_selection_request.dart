import 'dart:math';

/// Immutable metadata for one intentional selection, including retries.
class GroupSelectionRequest {
  GroupSelectionRequest({
    required this.groupId,
    required this.placeId,
    required this.generationId,
    required this.groupVersion,
    required this.expectedSelectionId,
    String? requestId,
  }) : requestId = requestId ?? _newRequestId();

  final String groupId;
  final String placeId;
  final String generationId;
  final int groupVersion;
  final String? expectedSelectionId;
  final String requestId;

  static String _newRequestId() {
    final random = Random.secure();
    return List.generate(
      32,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
  }

  Map<String, dynamic> toMap() => {
    'action': 'select',
    'groupId': groupId,
    'placeId': placeId,
    'generationId': generationId,
    'groupVersion': groupVersion,
    'requestId': requestId,
    'expectedSelectionId': expectedSelectionId,
  };
}
