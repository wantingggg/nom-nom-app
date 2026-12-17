import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/nom_nom_mascot.dart';
import '../widgets/scroll_when_needed.dart';
import 'distance_screen.dart';

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  double _budget = 25;

  void _continueToDistance(double? budget) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DistanceScreen(budget: budget)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: ScrollWhenNeeded(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      foregroundColor: AppTheme.brown,
                    ),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  TextButton(
                    onPressed: () => _continueToDistance(null),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.brown,
                      textStyle: AppTheme.secondaryButtonLabel,
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
              const SizedBox(height: 32),
              const Text(
                'What feels comfy for one meal?',
                style: AppTheme.splashTitle,
              ),
              const SizedBox(height: 10),
              const SizedBox(
                width: double.infinity,
                child: Text(
                  'I will find tasty places that won’t surprise your wallet.',
                  style: AppTheme.splashDescription,
                ),
              ),
              const Spacer(),
              const Center(child: NomNomBudgetMascot(width: 290)),
              const Spacer(),
              Center(
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontFamily: AppTheme.condensedFont,
                      color: AppTheme.darkText,
                    ),
                    children: [
                      TextSpan(
                        text: 'RM ${_budget.round()}',
                        style: const TextStyle(
                          fontSize: 35,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                        ),
                      ),
                      // const TextSpan(
                      //   text: '  / per person',
                      //   style: TextStyle(
                      //     fontSize: 16,
                      //     color: AppTheme.mutedText,
                      //   ),
                      // ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 8,
                  activeTrackColor: AppTheme.brown,
                  inactiveTrackColor: const Color(0xFFE5DED5),
                  thumbColor: AppTheme.brown,
                  overlayColor: AppTheme.brown.withValues(alpha: 0.12),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 13,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 22,
                  ),
                ),
                child: Slider(
                  value: _budget,
                  min: 5,
                  max: 100,
                  divisions: 19,
                  onChanged: (newValue) {
                    setState(() {
                      _budget = newValue;
                    });
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('RM5', style: AppTheme.splashDescription),
                    Text('RM100+', style: AppTheme.splashDescription),
                  ],
                ),
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: () => _continueToDistance(_budget),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: const Text('Set Budget'),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}