import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/app_theme.dart';
import '../services/location_service.dart';
import '../services/user_profile_service.dart';
import '../widgets/nom_nom_mascot.dart';
import '../widgets/scroll_when_needed.dart';
import 'budget_screen.dart';
import 'home/home_screen.dart';

class EnableLocationScreen extends StatefulWidget {
  const EnableLocationScreen({super.key, this.isOnboarding = true});

  final bool isOnboarding;

  @override
  State<EnableLocationScreen> createState() => _EnableLocationScreenState();
}

class _EnableLocationScreenState extends State<EnableLocationScreen> {
  bool _isRequestingLocation = false;
  bool _isSaving = false;
  bool _skipped = false;

  void _continueAfterLocation() {
    if (widget.isOnboarding) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const BudgetScreen()));
      return;
    }

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  Future<void> _enableLocation() async {
    setState(() => _isRequestingLocation = true);

    try {
      final position = await LocationService().requestCurrentPosition();
      if (!mounted || _skipped) return;

      // From here the saved area is being replaced, so Skip has to wait.
      setState(() => _isSaving = true);
      await UserProfileService().saveLocationPreferences(
        useCurrentLocation: true,
        currentLocation: GeoPoint(position.latitude, position.longitude),
      );

      if (!mounted) return;
      _continueAfterLocation();
    } catch (error) {
      if (!mounted || _skipped) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is LocationException
                ? error.message
                : 'Couldn’t set your location. Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isRequestingLocation = false;
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _skipLocation() async {
    if (!widget.isOnboarding) {
      // Existing users keep whatever location preference they have saved.
      if (_skipped || _isSaving) return;
      _skipped = true;
      _continueAfterLocation();
      return;
    }

    setState(() => _isRequestingLocation = true);

    try {
      await UserProfileService().saveLocationPreferences(
        useCurrentLocation: false,
      );

      if (!mounted) return;
      _continueAfterLocation();
    } finally {
      if (mounted) {
        setState(() => _isRequestingLocation = false);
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
                    // Waiting for GPS must not keep an existing user from Home.
                    onPressed:
                        _isSaving ||
                            (_isRequestingLocation && widget.isOnboarding)
                        ? null
                        : _skipLocation,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.brown,
                      textStyle: AppTheme.secondaryButtonLabel,
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
              const SizedBox(height: 32),
              const Text('Where are you?', style: AppTheme.splashTitle),
              const SizedBox(height: 10),
              const SizedBox(
                width: double.infinity,
                child: Text(
                  'Enable location so we can show you the best restaurants near you and help you discover what is worth trying.',
                  style: AppTheme.splashDescription,
                ),
              ),
              const Spacer(),
              const Center(child: NomNomLocationMascot(width: 310)),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _isRequestingLocation ? null : _enableLocation,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    elevation: 3,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: Text(
                    _isRequestingLocation
                        ? 'Finding your location...'
                        : 'Enable location',
                  ),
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
