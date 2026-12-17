import 'package:flutter/material.dart';
import '../services/user_profile_service.dart';
import '../theme/app_theme.dart';
import '../widgets/nom_nom_mascot.dart';
import '../widgets/scroll_when_needed.dart';
import 'home/home_screen.dart';

class DistanceScreen extends StatefulWidget {
  const DistanceScreen({super.key, required this.budget});

  final double? budget;

  @override
  State<DistanceScreen> createState() => _DistanceScreenState();
}

class _DistanceScreenState extends State<DistanceScreen> {
  double _distanceKm = 3;
  bool _isSaving = false;

  Future<void> _savePreferences(double? distanceKm) async {
    setState(() => _isSaving = true);

    try {
      await UserProfileService().saveOnboardingPreferences(
        budgetPerPerson: widget.budget,
        preferredDistanceKm: distanceKm,
      );

      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const HomeScreen(),
        ),
        (route) => false,
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save preferences. Please try again.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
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
                    onPressed: _isSaving
                        ? null
                        : () => _savePreferences(null),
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
                'How far should we hunt for food?',
                style: AppTheme.splashTitle,
              ),
              const SizedBox(height: 10),
              const SizedBox(
                width: double.infinity,
                child: Text(
                  'Your mascot can search nearby or roam a little farther.',
                  style: AppTheme.splashDescription,
                ),
              ),
              const Spacer(),
              const Center(child: NomNomDistanceMascot(width: 290)),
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
                        text: '${_distanceKm.round()} km',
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
                  value: _distanceKm,
                  min: 1,
                  max: 15,
                  divisions: 14,
                  onChanged: (newValue) {
                    setState(() {
                      _distanceKm = newValue;
                    });
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('1km', style: AppTheme.splashDescription),
                    Text('15km', style: AppTheme.splashDescription),
                  ],
                ),
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _isSaving
                      ? null
                      : () => _savePreferences(_distanceKm),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: Text(_isSaving ? 'Saving...' : 'Set Distance'),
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