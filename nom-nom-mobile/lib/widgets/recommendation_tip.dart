import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'nom_nom_mascot.dart';

class RecommendationTip extends StatelessWidget {
  const RecommendationTip({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    decoration: BoxDecoration(
      color: const Color(0xFFFFFBEB),
      border: Border.all(color: const Color(0xFFF4D998)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const NomNomThinkingMascot(size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(
                  text: 'Nom Nom Tip: ',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: text),
              ],
            ),
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 11,
              height: 1.4,
              color: AppTheme.brown,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}
