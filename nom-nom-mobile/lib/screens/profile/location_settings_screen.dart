import 'package:flutter/material.dart';
import '../../services/user_profile_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';

class LocationSettingsScreen extends StatefulWidget {
  const LocationSettingsScreen({super.key});

  @override
  State<LocationSettingsScreen> createState() => _LocationSettingsScreenState();
}

class _LocationSettingsScreenState extends State<LocationSettingsScreen> {
  static const _areas = [
    'Sunway',
    'Subang Jaya',
    'Petaling Jaya',
    'Bukit Bintang',
    'KLCC',
  ];

  bool _useCurrentLocation = false;
  String _baseArea = 'Sunway';
  bool _isLoadingPreferences = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    var useCurrentLocation = _useCurrentLocation;
    var baseArea = _baseArea;

    try {
      final data = await UserProfileService().getCurrentUserProfile();
      final savedArea = data['baseArea'] as String?;
      useCurrentLocation = data['useCurrentLocation'] as bool? ?? false;
      baseArea = _areas.contains(savedArea) ? savedArea! : 'Sunway';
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

  Future<void> _saveChanges() async {
    setState(() => _isSaving = true);

    try {
      await UserProfileService().saveLocationPreferences(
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
              const Center(child: NomNomLocationMascot(width: 240)),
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
              const SizedBox(height: 24),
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
              const SizedBox(height: 20),
              const Text(
                'Area',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey(_baseArea),
                initialValue: _baseArea,
                isExpanded: true,
                onChanged: _useCurrentLocation
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _baseArea = value);
                        }
                      },
                items: _areas
                    .map(
                      (area) =>
                          DropdownMenuItem(value: area, child: Text(area)),
                    )
                    .toList(),
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.darkText,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: _useCurrentLocation
                      ? const Color(0xFFF3F4F6)
                      : AppTheme.background,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  border: _areaBorder(),
                  enabledBorder: _areaBorder(),
                  disabledBorder: _areaBorder(color: const Color(0xFFE2E8F0)),
                  focusedBorder: _areaBorder(color: AppTheme.brown, width: 1.5),
                ),
              ),
              const SizedBox(height: 36),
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
                  child: Text(_isSaving ? 'Saving...' : 'Save location'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  OutlineInputBorder _areaBorder({
    Color color = const Color(0xFFF4D998),
    double width = 1,
  }) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(20),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}