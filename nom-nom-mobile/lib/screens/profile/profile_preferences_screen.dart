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
import '../home/home_screen.dart';
import '../group_dining/group_dining_screen.dart';
import '../directory/directory_shared_controller.dart';
import '../favourites/favourites_screen.dart';
import '../assistant/assistant_screen.dart';

BoxDecoration _surfaceDecoration({double radius = 18}) {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: Color(0xFFE8E5E0)),
  );
}

class ProfileRecommendationsMenu extends StatelessWidget {
  const ProfileRecommendationsMenu({super.key, this.onPreferencesChanged});

  final VoidCallback? onPreferencesChanged;

  Future<void> _open(BuildContext context, Widget screen) async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => screen));
    if (saved == true && context.mounted) onPreferencesChanged?.call();
  }

  @override
  Widget build(BuildContext context) => _MenuGroup(
    children: [
      _ProfileMenuItem(
        icon: Icons.restaurant_outlined,
        title: 'Food Preferences',
        subtitle: 'Cuisine and Halal preferences',
        onTap: () => _open(context, const FoodPreferencesScreen()),
      ),
      _ProfileMenuItem(
        icon: Icons.tune_rounded,
        title: 'Budget & Distance',
        subtitle: 'Your discovery filters',
        onTap: () => _open(context, const BudgetDistanceScreen()),
      ),
      _ProfileMenuItem(
        icon: Icons.location_on_outlined,
        title: 'Location Settings',
        subtitle: 'Use your current location',
        onTap: () => _open(context, const LocationSettingsScreen()),
      ),
    ],
  );
}

class ProfilePreferencesScreen extends StatefulWidget {
  const ProfilePreferencesScreen({
    super.key,
    this.sharedDirectory,
    this.embedded = false,
    this.onPreferencesChanged,
  });
  final DirectorySharedController? sharedDirectory;
  final bool embedded;
  final VoidCallback? onPreferencesChanged;

  @override
  State<ProfilePreferencesScreen> createState() =>
      _ProfilePreferencesScreenState();
}

class _ProfilePreferencesScreenState extends State<ProfilePreferencesScreen> {
  bool _isSigningOut = false;
  bool _isDeletingAccount = false;

  Future<bool> _showAccountConfirmation({
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTheme.brandName.copyWith(
                  fontSize: 30,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                message,
                style: AppTheme.splashDescription.copyWith(
                  fontSize: 14,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.darkText,
                          side: const BorderSide(color: Color(0xFFE5E0DA)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: AppTheme.primaryButtonLabel.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FilledButton(
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        style: FilledButton.styleFrom(
                          backgroundColor: destructive
                              ? const Color(0xFFBA4E49)
                              : AppTheme.brown,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: AppTheme.primaryButtonLabel.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: Text(confirmLabel),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await _showAccountConfirmation(
      title: 'Log out?',
      message: 'Are you sure you want to log out of your account?',
      confirmLabel: 'Log Out',
    );
    if (confirmed && mounted) await _signOut();
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await _showAccountConfirmation(
      title: 'Delete account?',
      message:
          'Your account and saved data will be permanently deleted. '
          'This cannot be undone.',
      confirmLabel: 'Delete Account',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final password = await _requestPasswordForDeletion();
    if (password == null || !mounted) return;

    setState(() => _isDeletingAccount = true);
    try {
      await AuthService().deleteAccount(password: password);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const SplashScreen()),
        (route) => false,
      );
    } on AuthException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _isDeletingAccount = false);
    }
  }

  Future<String?> _requestPasswordForDeletion() async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final password = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Confirm password',
                  style: AppTheme.brandName.copyWith(
                    fontSize: 27,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Enter your password to permanently delete your account.',
                  style: AppTheme.splashDescription.copyWith(fontSize: 13),
                ),
                const SizedBox(height: 18),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: 'Password',
                    filled: true,
                    fillColor: AppTheme.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFFE5E0DA)),
                    ),
                  ),
                  validator: (value) => value == null || value.isEmpty
                      ? 'Please enter your password.'
                      : null,
                  onFieldSubmitted: (_) {
                    if (formKey.currentState?.validate() == true) {
                      Navigator.of(dialogContext).pop(controller.text);
                    }
                  },
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          if (formKey.currentState?.validate() == true) {
                            Navigator.of(dialogContext).pop(controller.text);
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFBA4E49),
                        ),
                        child: const Text('Continue'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
    return password;
  }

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
                  fontSize: 20,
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
              const _SectionLabel(title: 'Your recommendations'),
              ProfileRecommendationsMenu(
                onPreferencesChanged: widget.onPreferencesChanged,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: _isSigningOut ? null : _confirmSignOut,
                  icon: const Icon(Icons.logout, size: 18),
                  label: Text(_isSigningOut ? 'Logging out...' : 'Log Out'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB42345),
                    backgroundColor: const Color(0xFFFFF1F3),
                    side: const BorderSide(color: Color(0xFFFFC7D0)),
                    textStyle: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: TextButton(
                  onPressed: _isDeletingAccount ? null : _confirmDeleteAccount,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFA65550),
                    minimumSize: const Size(48, 44),
                    textStyle: AppTheme.secondaryButtonLabel.copyWith(
                      letterSpacing: 0.3,
                    ),
                  ),
                  child: Text(
                    _isDeletingAccount
                        ? 'Deleting account...'
                        : 'Delete Account',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: widget.embedded
          ? null
          : AppBottomNavigation(
              selectedIndex: 4,
              onSelected: (index) async {
                if (index != 4 && widget.sharedDirectory != null) {
                  await widget.sharedDirectory!.refreshPreferences?.call();
                  if (!context.mounted) return;
                }
                if (index == 0) {
                  if (widget.sharedDirectory?.showDirectory != null) {
                    widget.sharedDirectory!.showDirectory!();
                    return;
                  }
                  Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const HomeScreen()));
                } else if (index == 1) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => const GroupDiningScreen(),
                    ),
                  );
                } else if (index == 2) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => AssistantScreen(
                        sharedDirectory: widget.sharedDirectory,
                      ),
                    ),
                  );
                } else if (index == 3) {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => FavouritesScreen(
                        sharedDirectory: widget.sharedDirectory,
                      ),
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
              child: const NomNomProfileMascot(size: 48),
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
