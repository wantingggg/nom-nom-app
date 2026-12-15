import 'package:flutter/material.dart';
import '../../models/malaysian_area.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../home/location_picker_screen.dart';

/// Saves the location preference ([UserProfileService.saveLocationPreferences]).
typedef SaveLocationPreferences =
    Future<void> Function({required bool useCurrentLocation, String? baseArea});

/// Resolves a saved area name the way Home, Bite Directory and Favourites do:
/// the legacy "Sunway" is Bandar Sunway; anything else must be one of the
/// shared [malaysianAreas]. Returns null when the name is not recognised.
MalaysianArea? resolveSavedArea(String? saved) {
  if (saved == null) return null;
  return findMalaysianArea(saved == 'Sunway' ? 'Bandar Sunway' : saved);
}

class LocationSettingsScreen extends StatefulWidget {
  const LocationSettingsScreen({
    super.key,
    this.loadProfile,
    this.saveLocation,
    this.pickArea,
  });

  /// Test seam; defaults to [UserProfileService.getCurrentUserProfile].
  final Future<Map<String, dynamic>> Function()? loadProfile;

  /// Test seam; defaults to [UserProfileService.saveLocationPreferences].
  final SaveLocationPreferences? saveLocation;

  /// Test seam; defaults to opening [LocationPickerScreen].
  final Future<LocationPickerSelection?> Function(
    BuildContext context,
    String selectedArea,
  )?
  pickArea;

  @override
  State<LocationSettingsScreen> createState() => _LocationSettingsScreenState();
}

class _LocationSettingsScreenState extends State<LocationSettingsScreen> {
  bool _useCurrentLocation = false;

  /// The base area exactly as it will be saved. Until the user picks an
  /// area this is the stored string, unchanged (for example the legacy
  /// "Sunway" or a name outside the shared list), so saving without a change
  /// never rewrites it. Null when nothing is saved and nothing is chosen.
  /// Turning Use current location on and off again keeps it.
  String? _baseArea;
  bool _isLoadingPreferences = true;
  bool _isSaving = false;

  MalaysianArea? get _resolvedArea => resolveSavedArea(_baseArea);
  bool get _canSave => !_isSaving && (_useCurrentLocation || _baseArea != null);

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    var useCurrentLocation = _useCurrentLocation;
    String? baseArea;

    try {
      final data =
          await (widget.loadProfile?.call() ??
              UserProfileService().getCurrentUserProfile());
      final savedArea = data['baseArea'];
      useCurrentLocation = data['useCurrentLocation'] as bool? ?? false;
      baseArea = savedArea is String && savedArea.trim().isNotEmpty
          ? savedArea
          : null;
    } catch (_) {
      // Keep the default location settings if loading fails.
    }

    if (!mounted) return;

    setState(() {
      _useCurrentLocation = useCurrentLocation;
      _baseArea = baseArea;
      _isLoadingPreferences = false;
    });
  }

  Future<void> _chooseArea() async {
    if (_useCurrentLocation || _isSaving) return;
    final current = _resolvedArea?.name ?? '';
    final selection =
        await (widget.pickArea?.call(context, current) ??
            Navigator.of(context).push<LocationPickerSelection>(
              MaterialPageRoute(
                builder: (_) => LocationPickerScreen(
                  selectedArea: current,
                  useCurrentLocation: false,
                ),
              ),
            ));
    if (!mounted || selection == null) return;
    setState(() {
      if (selection.useCurrentLocation) {
        // Same as turning the switch on; the chosen area is kept.
        _useCurrentLocation = true;
      } else if (selection.area != null) {
        _baseArea = selection.area!.name;
      }
    });
  }

  Future<void> _saveChanges() async {
    if (!_canSave) return;
    setState(() => _isSaving = true);

    try {
      await (widget.saveLocation ??
          UserProfileService().saveLocationPreferences)(
        useCurrentLocation: _useCurrentLocation,
        baseArea: _useCurrentLocation ? null : _baseArea,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Location settings saved.')));
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to save location settings. Please try again.'),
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
        child: SingleChildScrollView(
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
                'Location Settings',
                style: AppTheme.brandName.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Where should your next food adventure begin?',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 24),
              const Center(child: NomNomLocationMascot(width: 200)),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Use current location',
                          style: AppTheme.splashDescription.copyWith(
                            color: AppTheme.darkText,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Find places near you as you move.',
                          style: AppTheme.splashDescription,
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _useCurrentLocation,
                    onChanged: (value) {
                      setState(() => _useCurrentLocation = value);
                    },
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppTheme.brown,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Choose a base area below for your recommendations.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 36),
              const Text(
                'Base location',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.darkText,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Explore an area you know - or somewhere new.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 12),
              const Text(
                'Area',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.mutedText,
                ),
              ),
              const SizedBox(height: 8),
              _AreaField(
                label: _resolvedArea?.name ?? _baseArea,
                enabled: !_useCurrentLocation && !_isSaving,
                onTap: _chooseArea,
              ),
              if (_baseArea != null && _resolvedArea == null) ...[
                const SizedBox(height: 8),
                const Text(
                  'This saved area isn’t in Nom Nom’s area list. Choose an '
                  'area to change it.',
                  key: Key('unrecognised-area-note'),
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    height: 1.45,
                    color: AppTheme.mutedText,
                  ),
                ),
              ],
              const SizedBox(height: 36),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  key: const Key('save-location'),
                  onPressed: _canSave ? _saveChanges : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: AppTheme.brown.withValues(
                      alpha: 0.6,
                    ),
                    disabledForegroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: Text(_isSaving ? 'Saving...' : 'Save location'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The base area, styled like the previous dropdown: tapping it opens the
/// searchable area picker. Greyed out while Use current location is on.
class _AreaField extends StatelessWidget {
  const _AreaField({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String? label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final empty = label == null;
    return Material(
      color: enabled ? AppTheme.background : const Color(0xFFE0E0E0),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: enabled ? const Color(0xFFF4D998) : const Color(0xFFE2E8F0),
        ),
      ),
      child: InkWell(
        key: const Key('base-area-field'),
        borderRadius: BorderRadius.circular(20),
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 20,
                  color: enabled ? AppTheme.brown : const Color(0xFF9CA3AF),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label ?? 'Choose an area',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      fontWeight: empty ? FontWeight.w500 : FontWeight.w600,
                      letterSpacing: 0.3,
                      color: !enabled
                          ? const Color(0xFF999999)
                          : empty
                          ? AppTheme.mutedText
                          : AppTheme.darkText,
                    ),
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: enabled ? AppTheme.darkText : const Color(0xFF9CA3AF),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}