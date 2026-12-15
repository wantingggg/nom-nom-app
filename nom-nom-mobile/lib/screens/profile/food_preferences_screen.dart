import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import '../../models/profile_preferences.dart';
import '../../services/user_profile_service.dart';
import '../../widgets/preferences_load_error.dart';

/// Saves the choices ([UserProfileService.saveFoodPreferences]).
typedef SaveFoodPreferences =
    Future<void> Function({
      required bool halalRequired,
      required List<String> cuisinePreferences,
      required List<String> dietaryPreferences,
    });

class FoodPreferencesScreen extends StatefulWidget {
  const FoodPreferencesScreen({
    super.key,
    this.currentUid,
    this.loadProfile,
    this.savePreferences,
  });

  /// Test seam; defaults to the signed-in Firebase user.
  final String? Function()? currentUid;

  /// Test seam; defaults to [UserProfileService.getCurrentUserProfile].
  final Future<Map<String, dynamic>> Function()? loadProfile;

  /// Test seam; defaults to [UserProfileService.saveFoodPreferences].
  final SaveFoodPreferences? savePreferences;

  @override
  State<FoodPreferencesScreen> createState() => _FoodPreferencesScreenState();
}

class _FoodPreferencesScreenState extends State<FoodPreferencesScreen> {
  static const _moods = [
    _Mood(id: 'local_food', label: 'Local Food', emoji: '🇲🇾'),
    _Mood(id: 'chinese', label: 'Chinese', emoji: '🥡'),
    _Mood(id: 'indian', label: 'Indian', emoji: '🍛'),
    _Mood(id: 'japanese', label: 'Japanese', emoji: '🍣'),
    _Mood(id: 'korean', label: 'Korean', emoji: '🍲'),
    _Mood(id: 'thai', label: 'Thai', emoji: '🍜'),
    _Mood(id: 'western', label: 'Western', emoji: '🍔'),
    _Mood(id: 'indonesian', label: 'Indonesian', emoji: '🍢'),
    _Mood(id: 'vietnamese', label: 'Vietnamese', emoji: '🍜'),
    _Mood(id: 'italian', label: 'Italian', emoji: '🍝'),
    _Mood(id: 'mexican', label: 'Mexican', emoji: '🌮'),
    _Mood(id: 'middle_eastern', label: 'Middle Eastern', emoji: '🧆'),
    _Mood(id: 'cafe_dessert', label: 'Cafe & Dessert', emoji: '🍰'),
  ];

  final Set<String> _selectedMoodIds = {};

  void _toggleMood(String id) {
    setState(() {
      if (_selectedMoodIds.contains(id)) {
        _selectedMoodIds.remove(id);
      } else {
        _selectedMoodIds.add(id);
      }
    });
  }

  /// No longer shown; saved values are kept as they are.
  final Set<String> _selectedDietaryIds = {};

  bool _isHalalRequired = false;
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
    var isHalalRequired = false;
    var cuisineIds = const <String>[];
    var dietaryIds = const <String>[];

    try {
      final uid = _uid;
      final data =
          await (widget.loadProfile?.call() ??
              UserProfileService().getCurrentUserProfile());
      final savedCuisines = data['cuisinePreferences'];
      final savedDietary = data['dietaryPreferences'];
      // A missing or unreadable profile, or another account's, is a failed
      // load: saving it would replace the real preferences with blanks.
      if (uid != null &&
          uid == _uid &&
          data.isNotEmpty &&
          (savedCuisines == null || savedCuisines is List) &&
          (savedDietary == null || savedDietary is List)) {
        final preferences = ProfileRecommendationPreferences.fromFirestore(
          data,
        );
        isHalalRequired = preferences.halalRequired ?? false;
        cuisineIds = preferences.cuisineIds ?? const [];
        dietaryIds = [...?(savedDietary as List?)?.whereType<String>()];
        loadedUid = uid;
      }
    } catch (_) {
      // Shown as a failed load, with Retry.
    }

    if (!mounted) return;

    setState(() {
      _loadedUid = loadedUid;
      _isHalalRequired = isHalalRequired;
      _selectedMoodIds
        ..clear()
        ..addAll(cuisineIds);
      _selectedDietaryIds
        ..clear()
        ..addAll(dietaryIds);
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
          UserProfileService().saveFoodPreferences)(
        halalRequired: _isHalalRequired,
        cuisinePreferences: _selectedMoodIds.toList(),
        dietaryPreferences: _selectedDietaryIds.toList(),
      );

      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Food preferences saved.')));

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
                'Food Preferences',
                style: AppTheme.brandName.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tell Nom Nom what you love to eat.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 36),
              SizedBox(
                width: double.infinity,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Halal Required 🛡️',
                                style: AppTheme.splashDescription.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.black,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Only show Halal-certified places.',
                            style: AppTheme.splashDescription,
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _isHalalRequired,
                      onChanged: (value) {
                        setState(() => _isHalalRequired = value);
                      },
                      activeThumbColor: Colors.white,
                      activeTrackColor: AppTheme.brown,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 36),
              Text(
                'Favourite Cuisine',
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Pick as many as you like',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.start,
                spacing: 6,
                runSpacing: 7,
                children: _moods.map((mood) {
                  final isSelected = _selectedMoodIds.contains(mood.id);
                  return _MoodChip(
                    mood: mood,
                    isSelected: isSelected,
                    onTap: () => _toggleMood(mood.id),
                  );
                }).toList(),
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

class _MoodChip extends StatelessWidget {
  const _MoodChip({
    required this.mood,
    required this.isSelected,
    required this.onTap,
  });

  final _Mood mood;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final background = isSelected ? AppTheme.brown : Colors.white;
    final foreground = isSelected
        ? const Color(0xFFFFF7E6)
        : const Color(0xFF475569);

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? AppTheme.brown : const Color(0xFFE2E8F0),
            ),
          ),
          child: Text(
            '${mood.label} ${mood.emoji}',
            style: AppTheme.moodChip.copyWith(
              fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}

class _Mood {
  const _Mood({required this.id, required this.label, required this.emoji});

  final String id;
  final String label;
  final String emoji;
}
