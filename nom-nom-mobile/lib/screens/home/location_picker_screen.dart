import 'package:flutter/material.dart';
import '../../models/malaysian_area.dart';
import '../../theme/app_theme.dart';

class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({super.key, required this.selectedArea});

  final String selectedArea;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _showPopular = true;

  static const _popularAreaNames = [
    'Bandar Sunway',
    'Subang Jaya',
    'Petaling Jaya',
    'Kuala Lumpur',
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matchingAreas = malaysianAreas.where((area) {
      return area.name.toLowerCase().contains(_query.toLowerCase());
    }).toList();
    final popularAreas = _popularAreaNames
        .map(findMalaysianArea)
        .whereType<MalaysianArea>()
        .toList();
    final visibleAreas = _query.isNotEmpty
        ? matchingAreas
        : _showPopular
        ? popularAreas
        : malaysianAreas;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 48),
                  Expanded(
                    child: Text(
                      widget.selectedArea,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.brandName.copyWith(fontSize: 22),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    color: AppTheme.darkText,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 44,
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  textAlignVertical: TextAlignVertical.center,
                  onChanged: (value) => setState(() => _query = value.trim()),
                  style: const TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    color: AppTheme.darkText,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Find an area',
                    hintStyle: const TextStyle(
                      fontFamily: AppTheme.poppinsFont,
                      fontSize: 14,
                      color: Color(0xFF8FA4C5),
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.only(right: 14),
                    prefixIcon: const Padding(
                      padding: EdgeInsets.only(left: 14),
                      child: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: AppTheme.brown,
                      ),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 44,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                    border: _searchBorder(),
                    enabledBorder: _searchBorder(),
                    focusedBorder: _searchBorder(
                      color: AppTheme.brown,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    _AreaFilterChip(
                      label: 'Popular',
                      selected: _showPopular,
                      onSelected: () => setState(() => _showPopular = true),
                    ),
                    _AreaFilterChip(
                      label: 'All areas',
                      selected: !_showPopular,
                      onSelected: () => setState(() => _showPopular = false),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ClipRect(
                  child: visibleAreas.isEmpty
                      ? const Center(
                          child: Text(
                            'No areas found',
                            style: TextStyle(
                              fontFamily: AppTheme.poppinsFont,
                              color: AppTheme.mutedText,
                            ),
                          ),
                        )
                      : ListView.builder(
                          clipBehavior: Clip.hardEdge,
                          padding: EdgeInsets.zero,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: visibleAreas.length,
                          itemBuilder: (context, index) {
                            final area = visibleAreas[index];
                            return _AreaTile(
                              area: area,
                              selected: widget.selectedArea == area.name,
                              onTap: _selectArea,
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _selectArea(MalaysianArea area) {
    Navigator.of(context).pop(area);
  }

  OutlineInputBorder _searchBorder({
    Color color = const Color(0xFFF4D998),
    double width = 1,
  }) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}

class _AreaFilterChip extends StatelessWidget {
  const _AreaFilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onSelected(),
      labelStyle: TextStyle(
        fontFamily: AppTheme.poppinsFont,
        fontSize: 12,
        letterSpacing: 0.3,
        color: selected ? Colors.white : AppTheme.mutedText,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      backgroundColor: Colors.white,
      selectedColor: AppTheme.brown,
      side: BorderSide(
        color: selected ? AppTheme.brown : const Color(0xFFE2E8F0),
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
    );
  }
}

class _AreaTile extends StatelessWidget {
  const _AreaTile({
    required this.area,
    required this.selected,
    required this.onTap,
  });

  final MalaysianArea area;
  final bool selected;
  final ValueChanged<MalaysianArea> onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      title: Text(
        area.name,
        style: const TextStyle(
          fontFamily: AppTheme.poppinsFont,
          fontSize: 16,
          color: AppTheme.darkText,
          letterSpacing: 0.3,
        ),
      ),
      trailing: selected
          ? const Icon(Icons.check_rounded, color: AppTheme.brown, size: 20)
          : null,
      onTap: () => onTap(area),
    );
  }
}