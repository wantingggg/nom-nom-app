import 'package:flutter/material.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import '../../models/profile_preferences.dart';
import '../../services/user_profile_service.dart';

class BudgetDistanceScreen extends StatefulWidget {
  const BudgetDistanceScreen({super.key});

  @override
  State<BudgetDistanceScreen> createState() => _BudgetDistanceScreenState();
}

class _BudgetDistanceScreenState extends State<BudgetDistanceScreen> {
  double _budget = 25;
  double _distanceKm = 3;
  bool _hasSavedBudget = false;
  bool _hasSavedDistance = false;
  bool _isLoadingPreferences = true;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    var budget = _budget;
    var distanceKm = _distanceKm;
    var hasSavedBudget = false;
    var hasSavedDistance = false;

    try {
      final data = await UserProfileService().getCurrentUserProfile();
      final preferences = ProfileRecommendationPreferences.fromFirestore(data);
      if (preferences.budgetPerPerson != null) {
        budget = preferences.budgetPerPerson!;
        hasSavedBudget = true;
      }
      if (preferences.preferredDistanceKm != null) {
        distanceKm = preferences.preferredDistanceKm!;
        hasSavedDistance = true;
      }
    } catch (_) {
      // Keep the editor values without presenting them as saved preferences.
    }

    if (!mounted) return;

    setState(() {
      _budget = budget;
      _distanceKm = distanceKm;
      _hasSavedBudget = hasSavedBudget;
      _hasSavedDistance = hasSavedDistance;
      _isLoadingPreferences = false;
    });
  }

  bool _isSaving = false;

  Future<void> _saveChanges() async {
    setState(() => _isSaving = true);

    try {
      await UserProfileService().saveBudgetAndDistancePreferences(
        budgetPerPerson: _budget,
        preferredDistanceKm: _distanceKm,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Budget and Distance saved.')),
      );

      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to save preferences. Please try again.'),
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
    if (_isLoadingPreferences) {
      return const Scaffold(
        backgroundColor: AppTheme.background,
        body: SafeArea(
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                color: AppTheme.brown,
                strokeWidth: 2.5,
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                style: IconButton.styleFrom(foregroundColor: AppTheme.brown),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(height: 32),
              Text(
                'Budget & Distance',
                style: AppTheme.brandName.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Good food, within your comfort zone.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7E6),
                  border: Border.all(color: const Color(0xFFF7DFA8)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wallet, color: AppTheme.brown, size: 16),
                    SizedBox(width: 4),
                    Text(
                      'Good food that feels comfy for your wallet.',
                      style: AppTheme.aiFoodGuide,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Budget per meal',
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Your preferred maximum spend per person.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 20),
              Center(
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontFamily: AppTheme.condensedFont,
                      color: AppTheme.darkText,
                    ),
                    children: [
                      TextSpan(
                        text: _hasSavedBudget
                            ? 'RM ${_budget.round()}'
                            : 'Not set',
                        style: const TextStyle(
                          fontSize: 35,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                        ),
                      ),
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
                      _hasSavedBudget = true;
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
              Text(
                'Search Distance',
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              Center(
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontFamily: AppTheme.condensedFont,
                      color: AppTheme.darkText,
                    ),
                    children: [
                      TextSpan(
                        text: _hasSavedDistance
                            ? '${_distanceKm.round()} km'
                            : 'Not set',
                        style: const TextStyle(
                          fontSize: 35,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                        ),
                      ),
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
                      _hasSavedDistance = true;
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
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _isSaving ? null : _saveChanges,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: Text(_isSaving ? 'Saving...' : 'Save Preferences'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
