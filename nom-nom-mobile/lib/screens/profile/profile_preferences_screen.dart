import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:nom_nom_mobile/screens/profile/location_settings_screen.dart';
import 'package:nom_nom_mobile/screens/profile/budget_distance_screen.dart';
import 'package:nom_nom_mobile/screens/profile/personal_information_screen.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/bottom_navigation_bar.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../splash_screen.dart';
import 'package:nom_nom_mobile/screens/profile/food_preferences_screen.dart';

BoxDecoration _surfaceDecoration({double radius = 18}) {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: Color(0xFFE8E5E0)),
  );
}

class ProfilePreferencesScreen extends StatefulWidget {
  const ProfilePreferencesScreen({super.key});

  @override
  State<ProfilePreferencesScreen> createState() =>
      _ProfilePreferencesScreenState();
}

class _ProfilePreferencesScreenState extends State<ProfilePreferencesScreen> {
  bool _isSigningOut = false;

  Future<void> _signOut() async {
    setState(() => _isSigningOut = true);

    try {
      await AuthService().signOut();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const SplashScreen()),
        (route) => false,
      );
    } finally {
      if (mounted) {
        setState(() => _isSigningOut = false);
      }
    }
  }

  void _showNotReadyMessage(String feature) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$feature will be added next.')));
  }

  void _handleNavigationSelected(int index) {
    if (index != 4) {
      _showNotReadyMessage('This page');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final username = user?.displayName ?? 'Nom Nom Foodie';
    final email = user?.email ?? '';

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Profile & Preferences',
                style: AppTheme.brandName.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'A little about you. Better bites for you.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 24),
              _ProfileCard(
                username: username,
                email: email,
                onEdit: () async {
                  final didSave = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => const PersonalInformationScreen(),
                    ),
                  );

                  if (didSave == true && mounted) {
                    setState(() {});
                  }
                },
              ),
              // const _SectionLabel(title: 'Account'),
              // _MenuGroup(
              //   children: [
              //     _ProfileMenuItem(
              //       icon: Icons.person_outline_rounded,
              //       title: 'Personal Information',
              //       subtitle: 'Name and email',
              //       onTap: () async {
              //         final didSave = await Navigator.of(context).push<bool>(
              //           MaterialPageRoute(
              //             builder: (_) => const PersonalInformationScreen(),
              //           ),
              //         );

              //         if (didSave == true && mounted) {
              //           setState(() {});
              //         }
              //       },
              //     ),
              //   ],
              // ),
              const _SectionLabel(title: 'Your recommendations'),
              _MenuGroup(
                children: [
                  _ProfileMenuItem(
                    icon: Icons.restaurant_outlined,
                    title: 'Food Preferences',
                    subtitle: 'Cuisine and Halal preferences',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FoodPreferencesScreen(),
                        ),
                      );
                    },
                  ),
                  _ProfileMenuItem(
                    icon: Icons.tune_rounded,
                    title: 'Budget & Distance',
                    subtitle: 'Your discovery filters',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const BudgetDistanceScreen(),
                        ),
                      );
                    },
                  ),
                  _ProfileMenuItem(
                    icon: Icons.location_on_outlined,
                    title: 'Location Settings',
                    subtitle: 'Use your current location',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const LocationSettingsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: _isSigningOut ? null : _signOut,
                  icon: const Icon(Icons.logout, size: 18),
                  label: Text(_isSigningOut ? 'Logging out...' : 'Log Out'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF98501C),
                    side: const BorderSide(color: Color(0xFFE8E5E0)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: TextButton(
                  onPressed: () => _showNotReadyMessage('Delete account'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFA65550),
                    minimumSize: const Size(48, 44),
                    textStyle: AppTheme.secondaryButtonLabel.copyWith(
                      letterSpacing: 0.3,
                    ),
                  ),
                  child: const Text('Delete Account'),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: AppBottomNavigation(
        selectedIndex: 4,
        onSelected: (index) {
          if (index == 0) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const ProfilePreferencesScreen(),
              ),
            );
          }
        },
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.username,
    required this.email,
    required this.onEdit,
  });

  final String username;
  final String email;
  final Future<void> Function() onEdit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: _surfaceDecoration(radius: 20),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFFACC15), width: 2),
            ),
            child: Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFFFF9EB),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFF59E0B), width: 2),
              ),
              child: const NomNomProfileMascot(size: 36),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  username,
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  email,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: AppTheme.mutedText,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () {
              onEdit();
            },
            style: IconButton.styleFrom(foregroundColor: AppTheme.brown),
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppTheme.mutedText,
          letterSpacing: 1.3,
        ),
      ),
    );
  }
}

class _MenuGroup extends StatelessWidget {
  const _MenuGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: _surfaceDecoration(),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            for (int i = 0; i < children.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: Color(0xFFE8E5E0),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _ProfileMenuItem extends StatelessWidget {
  const _ProfileMenuItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Color(0xFFFFF3DA),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: Color(0xFF98501C), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: AppTheme.splashDescription.copyWith(
                      fontSize: 12,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.mutedText,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}
