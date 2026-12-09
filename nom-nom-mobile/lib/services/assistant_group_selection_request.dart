import 'dart:math';

/// Immutable metadata for one selection attempt and its retries.
class AssistantGroupSelectionRequest {
  AssistantGroupSelectionRequest({
    required this.groupId,
    required this.sessionId,
    required this.generationId,
    required this.messageId,
    required this.placeId,
    required this.groupVersion,
    required this.expectedSelectionId,
    String? requestId,
  }) : requestId = requestId ?? _newRequestId();

  final String groupId;
  final String sessionId;
  final String generationId;
  final String messageId;
  final String placeId;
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
    'action': 'selectAssistant',
    'groupId': groupId,
    'sessionId': sessionId,
    'generationId': generationId,
    'messageId': messageId,
    'placeId': placeId,
    'groupVersion': groupVersion,
    'expectedSelectionId': expectedSelectionId,
    'requestId': requestId,
  };
}
