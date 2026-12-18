import 'package:flutter/material.dart';
import '../../models/malaysian_area.dart';
import '../../theme/app_theme.dart';
import '../../widgets/keyboard_dismiss_area.dart';

const _gold = Color(0xFFF4D998);
const _selectedBeige = Color(0xFFF7F2EA);

/// Warm-neutral feedback in place of the default grey.
final _warmOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
  const warm = Color(0xFF8B6F47);
  if (states.contains(WidgetState.pressed)) return warm.withValues(alpha: 0.12);
  if (states.contains(WidgetState.hovered)) return warm.withValues(alpha: 0.06);
  return Colors.transparent;
});

class LocationPickerSelection {
  const LocationPickerSelection.current()
    : area = null,
      useCurrentLocation = true;

  const LocationPickerSelection.area(MalaysianArea selectedArea)
    : area = selectedArea,
      useCurrentLocation = false;

  final MalaysianArea? area;
  final bool useCurrentLocation;
}

class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({
    super.key,
    required this.selectedArea,
    required this.useCurrentLocation,
    this.currentSearchArea,
  });

  final String selectedArea;
  final bool useCurrentLocation;

  /// Shown below the title; omitted where no area is being searched.
  final String? currentSearchArea;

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
      body: KeyboardDismissSafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Select Location',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.brandName.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    color: AppTheme.brown,
                  ),
                ],
              ),
              if (widget.currentSearchArea case final area?)
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      size: 16,
                      color: AppTheme.brown,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Currently exploring $area',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.splashDescription,
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 16),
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
              _CurrentLocationTile(
                selected: widget.useCurrentLocation,
                onTap: () => Navigator.of(
                  context,
                ).pop(const LocationPickerSelection.current()),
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
                    : Align(
                        alignment: Alignment.topCenter,
                        child: Material(
                          key: const Key('area-group'),
                          color: Colors.white,
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                            side: const BorderSide(color: Color(0xFFE8E5E0)),
                          ),
                          child: ListView.separated(
                            // A short list ends with its last row.
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            itemCount: visibleAreas.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              color: Color(0xFFE8E5E0),
                            ),
                            itemBuilder: (context, index) {
                              final area = visibleAreas[index];
                              return _AreaTile(
                                area: area,
                                selected:
                                    !widget.useCurrentLocation &&
                                    widget.selectedArea == area.name,
                                outlineRadius: BorderRadius.vertical(
                                  top: Radius.circular(index == 0 ? 18 : 0),
                                  bottom: Radius.circular(
                                    index == visibleAreas.length - 1 ? 18 : 0,
                                  ),
                                ),
                                onTap: _selectArea,
                              );
                            },
                          ),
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
    Navigator.of(context).pop(LocationPickerSelection.area(area));
  }

  OutlineInputBorder _searchBorder({Color color = _gold, double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}

/// A tappable row with warm feedback and an outline for keyboard focus.
class _PickerRow extends StatefulWidget {
  const _PickerRow({
    required this.onTap,
    required this.color,
    required this.borderRadius,
    required this.selected,
    required this.child,
    this.borderColor,
  });

  final VoidCallback onTap;
  final Color color;
  final BorderRadius borderRadius;
  final bool selected;
  final Color? borderColor;
  final Widget child;

  @override
  State<_PickerRow> createState() => _PickerRowState();
}

class _PickerRowState extends State<_PickerRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = _focused ? AppTheme.brown : widget.borderColor;
    return Semantics(
      selected: widget.selected,
      button: true,
      child: Material(
        color: widget.color,
        borderRadius: widget.borderRadius,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) => setState(() => _focused = focused),
          overlayColor: _warmOverlay,
          borderRadius: widget.borderRadius,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            foregroundDecoration: borderColor == null
                ? null
                : BoxDecoration(
                    border: Border.all(
                      color: borderColor,
                      width: _focused ? 2 : 1,
                    ),
                    borderRadius: widget.borderRadius,
                  ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _CurrentLocationTile extends StatelessWidget {
  const _CurrentLocationTile({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _PickerRow(
      onTap: onTap,
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      borderColor: _gold,
      selected: selected,
      child: Row(
        children: [
          const Icon(
            Icons.my_location_rounded,
            size: 20,
            color: AppTheme.brown,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Use current location',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppTheme.brown,
              ),
            ),
          ),
          Icon(
            selected ? Icons.check_rounded : Icons.chevron_right_rounded,
            color: AppTheme.brown,
            size: 20,
          ),
        ],
      ),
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
    required this.outlineRadius,
    required this.onTap,
  });

  final MalaysianArea area;
  final bool selected;

  /// Follows the container's corners on the first and last rows.
  final BorderRadius outlineRadius;
  final ValueChanged<MalaysianArea> onTap;

  @override
  Widget build(BuildContext context) {
    return _PickerRow(
      onTap: () => onTap(area),
      color: selected ? _selectedBeige : Colors.white,
      borderRadius: outlineRadius,
      selected: selected,
      child: Row(
        children: [
          Expanded(
            child: Text(
              area.name,
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 14,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                color: selected ? AppTheme.brown : AppTheme.darkText,
                letterSpacing: 0.3,
              ),
            ),
          ),
          if (selected)
            const Icon(Icons.check_rounded, size: 20, color: AppTheme.brown),
        ],
      ),
    );
  }
}
