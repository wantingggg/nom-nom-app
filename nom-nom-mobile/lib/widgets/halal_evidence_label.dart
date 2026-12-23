import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

String? halalEvidenceLabel(String? status) => switch (status) {
  'officially_verified' => "Listed in Malaysia's Official Halal Directory",
  'google_listed_halal' => 'Halal information from Google',
  _ => null,
};

const halalVerificationUnavailableMessage =
    'Official Halal information is temporarily unavailable.';

class HalalEvidenceLabel extends StatelessWidget {
  const HalalEvidenceLabel({super.key, required this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    final label = halalEvidenceLabel(status);
    if (label == null) return const SizedBox.shrink();
    return Text(
      label,
      style: const TextStyle(fontFamily: AppTheme.poppinsFont, fontSize: 11, color: AppTheme.mutedText),
    );
  }
}
