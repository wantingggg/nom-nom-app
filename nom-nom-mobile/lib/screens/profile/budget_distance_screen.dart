import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import '../../models/profile_preferences.dart';
import '../../services/user_profile_service.dart';
import '../../widgets/preferences_load_error.dart';

/// Saves the choices ([UserProfileService.saveBudgetAndDistancePreferences]).
typedef SaveBudgetAndDistance =
    Future<void> Function({
      required double budgetPerPerson,
      required double preferredDistanceKm,
    });

class BudgetDistanceScreen extends StatefulWidget {
  const BudgetDistanceScreen({
    super.key,
    this.currentUid,
    this.loadProfile,
    this.savePreferences,
  });

  /// Test seam; defaults to the signed-in Firebase user.
  final String? Function()? currentUid;

  /// Test seam; defaults to [UserProfileService.getCurrentUserProfile].
  final Future<Map<String, dynamic>> Function()? loadProfile;

  /// Test seam; defaults to
  /// [UserProfileService.saveBudgetAndDistancePreferences].
  final SaveBudgetAndDistance? savePreferences;

  @override
  State<BudgetDistanceScreen> createState() => _BudgetDistanceScreenState();
}

class _BudgetDistanceScreenState extends State<BudgetDistanceScreen> {
  static const _defaultBudget = 25.0;
  static const _defaultDistanceKm = 3.0;

  double _budget = _defaultBudget;
  double _distanceKm = _defaultDistanceKm;
  bool _hasSavedBudget = false;
  bool _hasSavedDistance = false;
  bool _isLoadingPreferences = true;

  /// Whose saved preferences are being edited. Null until they have loaded;
  /// saving is allowed only for this account.
  String? _loadedUid;

  String? get _uid => widget.currentUid != null
      ? widget.currentUid!()
      : FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    String? loadedUid;
    double? budget;
    double? distanceKm;

    try {
      final uid = _uid;
      final data =
          await (widget.loadProfile?.call() ??
              UserProfileService().getCurrentUserProfile());
      // A missing or unreadable profile, or another account's, is a failed
      // load: saving it would replace the real preferences with defaults.
      if (uid != null && uid == _uid && data.isNotEmpty) {
        final preferences = ProfileRecommendationPreferences.fromFirestore(
          data,
        );
        budget = preferences.budgetPerPerson;
        distanceKm = preferences.preferredDistanceKm;
        loadedUid = uid;
      }
    } catch (_) {
      // Shown as a failed load, with Retry.
    }

    if (!mounted) return;

    setState(() {
      _loadedUid = loadedUid;
      _budget = budget ?? _defaultBudget;
      _distanceKm = distanceKm ?? _defaultDistanceKm;
      _hasSavedBudget = budget != null;
      _hasSavedDistance = distanceKm != null;
      _isLoadingPreferences = false;
    });
  }

  void _retryLoading() {
    if (_isLoadingPreferences) return;
    setState(() => _isLoadingPreferences = true);
    _loadPreferences();
  }

  bool _isSaving = false;

  Future<void> _saveChanges() async {
    if (_isSaving || _isLoadingPreferences || _loadedUid == null) return;
    if (_loadedUid != _uid) {
      // The account changed: never save these choices to the new one.
      setState(() => _loadedUid = null);
      return;
    }
    setState(() => _isSaving = true);

    try {
      await (widget.savePreferences ??
          UserProfileService().saveBudgetAndDistancePreferences)(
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

    if (_loadedUid == null) {
      return PreferencesLoadError(onRetry: _retryLoading);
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
