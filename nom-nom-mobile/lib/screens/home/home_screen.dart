import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../widgets/bottom_navigation_bar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isRestaurantSelected = false;
  String _selectedFilter = 'All Bites';

  static const _filters = [
    _HomeFilter('Strict Halal', Icons.verified_user_outlined),
    _HomeFilter('All Bites', Icons.auto_awesome_rounded),
    _HomeFilter('Halal Certified', Icons.verified_user_outlined),
    _HomeFilter('Local Food', Icons.ramen_dining_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          // Later, replace this placeholder with GoogleMap.
          Positioned.fill(
            child: Container(
              color: const Color(0xFFE9E5DB),
              alignment: Alignment.center,
              child: const Text(
                'Map will appear here',
                style: AppTheme.splashDescription,
              ),
            ),
          ),

          Positioned(
            top: MediaQuery.paddingOf(context).top + 12,
            left: 16,
            right: 0,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          decoration: InputDecoration(
                            hintText: 'Search now...',
                            hintStyle: const TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              fontSize: 13,
                              color: Color(0xFF8FA4C5),
                            ),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              color: AppTheme.brown,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: EdgeInsets.zero,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: const BorderSide(
                                color: Color(0xFFF4D998),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: const BorderSide(
                                color: AppTheme.brown,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _RoundActionButton(
                        icon: Icons.tune_rounded,
                        onTap: () {},
                      ),
                      const SizedBox(width: 10),
                      _RoundActionButton(
                        icon: Icons.group_outlined,
                        backgroundColor: const Color(0xFFFFE5EC),
                        iconColor: const Color(0xFFBE185D),
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 42,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 16),
                    itemCount: _filters.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, index) {
                      final filter = _filters[index];
                      final isSelected = filter.label == _selectedFilter;

                      return ChoiceChip(
                        selected: isSelected,
                        onSelected: (_) {
                          setState(() => _selectedFilter = filter.label);
                        },
                        avatar: Icon(
                          filter.icon,
                          size: 17,
                          color: isSelected
                              ? const Color(0xFFFFD25A)
                              : AppTheme.brown,
                        ),
                        label: Text(filter.label),
                        labelStyle: TextStyle(
                          fontFamily: AppTheme.poppinsFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isSelected ? Colors.white : AppTheme.mutedText,
                        ),
                        backgroundColor: Colors.white,
                        selectedColor: AppTheme.brown,
                        side: BorderSide(
                          color: isSelected
                              ? AppTheme.brown
                              : const Color(0xFFE2E8F0),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // Mock restaurant marker.
          Positioned(
            top: 290,
            left: 180,
            child: GestureDetector(
              onTap: () {
                setState(() => _isRestaurantSelected = true);
              },
              child: Container(
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFA500),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.brown, width: 3),
                ),
                child: const Text('🍣', style: TextStyle(fontSize: 28)),
              ),
            ),
          ),

          // Only show after a marker is selected.
          if (_isRestaurantSelected)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _RestaurantPreviewCard(
                onClose: () {
                  setState(() => _isRestaurantSelected = false);
                },
              ),
            ),
        ],
      ),
      bottomNavigationBar: AppBottomNavigation(
        selectedIndex: 0,
        onSelected: (index) {
          // We will link Directory, AI Assistant, Favourites, and Profile later.
        },
      ),
    );
  }
}

class _HomeFilter {
  const _HomeFilter(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _RoundActionButton extends StatelessWidget {
  const _RoundActionButton({
    required this.icon,
    required this.onTap,
    this.backgroundColor = Colors.white,
    this.iconColor = AppTheme.brown,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color backgroundColor;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(icon, color: iconColor),
        ),
      ),
    );
  }
}

class _RestaurantPreviewCard extends StatelessWidget {
  const _RestaurantPreviewCard({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE8E5E0)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Sakura Dining',
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.darkText,
                  ),
                ),
              ),
              IconButton(
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '4.8 (1240)  •  Avg RM38  •  1.2 km',
              style: AppTheme.splashDescription,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: () {
                // Later: open RestaurantDetailsScreen.
              },
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
              ),
              child: const Text('View Restaurant Details'),
            ),
          ),
        ],
      ),
    );
  }
}
