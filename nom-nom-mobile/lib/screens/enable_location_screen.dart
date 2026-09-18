import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/nom_nom_mascot.dart';

class EnableLocationScreen extends StatefulWidget {
  const EnableLocationScreen({super.key});

  @override
  State<EnableLocationScreen> createState() => _EnableLocationScreenState();
}

class _EnableLocationScreenState extends State<EnableLocationScreen> {
  void _enableLocation() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Location permission will be connected next.'),
      ),
    );
  }

  void _skipLocation() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('You can enable location later from your profile.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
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
                    onPressed: _skipLocation,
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
              const Center(child: NomNomLocationMascot(width: 290)),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _enableLocation,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: const Text('Enable location'),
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