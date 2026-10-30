import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/nom_nom_mascot.dart';
import 'auth/login_screen.dart';
import 'auth/signup_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const _moods = [
    _Mood(id: 'halal', label: 'Halal Restaurants', emoji: '🛡️'),
    _Mood(id: 'local_food', label: 'Local Food', emoji: '🇲🇾'),
    _Mood(id: 'chinese', label: 'Chinese', emoji: '🥡'),
    _Mood(id: 'indian', label: 'Indian', emoji: '🍛'),
    _Mood(id: 'japanese', label: 'Japanese', emoji: '🍣'),
    _Mood(id: 'korean', label: 'Korean', emoji: '🍲'),
    _Mood(id: 'thai', label: 'Thai', emoji: '🍜'),
    _Mood(id: 'cafe_dessert', label: 'Cafe & Dessert', emoji: '🍰'),
  ];

  final Set<String> _selectedMoodIds = {'cafe_dessert', 'japanese'};

  void _toggleMood(String id) {
    setState(() {
      if (_selectedMoodIds.contains(id)) {
        _selectedMoodIds.remove(id);
      } else {
        _selectedMoodIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            children: [
              const _WelcomeHeader(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      const _MascotHero(),
                      const SizedBox(height: 26),
                      const _WelcomeTitle(),
                      const SizedBox(height: 12),

                      const SizedBox(
                        width: 260,
                        child: Text(
                          'Discover the best food experiences tailored to your taste and preferences.',
                          textAlign: TextAlign.center,
                          style: AppTheme.splashDescription,
                        ),
                      ),

                      const SizedBox(height: 28),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.explore_outlined,
                            size: 14,
                            color: Color(0xFFD97706),
                          ),

                          SizedBox(width: 5),
                          Text(
                            'Set a quick starting preference',
                            style: AppTheme.preferencePrompt,
                          ),
                        ],
                      ),

                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.center,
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
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: () {
                    final cuisineIds = _selectedMoodIds
                        .where((id) => id != 'halal')
                        .toList(growable: false);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SignupScreen(
                          initialCuisinePreferences: cuisineIds,
                          initialHalalRequired: _selectedMoodIds.contains(
                            'halal',
                          ),
                        ),
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    elevation: 3,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: const Text('Create an account'),
                ),
              ),

              const SizedBox(height: 5),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                    );
                  },
                  style: ButtonStyle(
                    foregroundColor: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.hovered)) {
                        return const Color(0xFF424242);
                      }
                      return const Color(0xFF757575);
                    }),
                    overlayColor: const WidgetStatePropertyAll(
                      Colors.transparent,
                    ),
                    textStyle: const WidgetStatePropertyAll(
                      AppTheme.secondaryButtonLabel,
                    ),
                  ),
                  child: const Text('Already have an account? Sign In'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WelcomeHeader extends StatelessWidget {
  const _WelcomeHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFFFF3D6),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFF4CF7D)),
          ),
          child: const Text('🥢', style: TextStyle(fontSize: 14)),
        ),

        const SizedBox(width: 10),
        const Text('Nom Nom', style: AppTheme.brandName),

        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF7E6),
            border: Border.all(color: const Color(0xFFF7DFA8)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                color: Color(0xFFF0A523),
                size: 15,
              ),
              SizedBox(width: 4),
              Text('AI Food Guide', style: AppTheme.aiFoodGuide),
            ],
          ),
        ),
      ],
    );
  }
}

class _MascotHero extends StatelessWidget {
  const _MascotHero();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 158,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Container(
            width: 144,
            height: 144,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF9EB),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFF4D998)),
            ),
            child: const NomNomMascot(size: 120),
          ),
          Positioned(
            bottom: 5,
            left: 30,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFF4D998)),
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1A1E293B),
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: const Text(
                "Hi, I'm Nom Nom!",
                style: AppTheme.mascotGreeting,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WelcomeTitle extends StatelessWidget {
  const _WelcomeTitle();

  @override
  Widget build(BuildContext context) {
    const style = AppTheme.splashTitle;

    return Column(
      children: [
        const Text('Find your next', textAlign: TextAlign.center, style: style),

        Text(
          'favourite bite',
          textAlign: TextAlign.center,
          style: style.copyWith(color: const Color(0xFF92400E)),
        ),

        const SizedBox(height: 2),
        const _WavyUnderline(width: 170),
      ],
    );
  }
}

class _WavyUnderline extends StatelessWidget {
  const _WavyUnderline({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size(width, 8), painter: _WavyUnderlinePainter());
  }
}

class _WavyUnderlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFBBF24)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final path = Path();

    for (double x = 0; x <= size.width; x++) {
      final y = 4 + 2 * math.sin(x / 8 * math.pi);

      if (x == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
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
