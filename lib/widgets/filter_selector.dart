import 'package:flutter/material.dart';

import '../models/filter_type.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

/// Horizontal glass pill selector for document enhancement filters.
class FilterSelector extends StatelessWidget {
  const FilterSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final FilterType selected;
  final ValueChanged<FilterType> onChanged;

  IconData _iconFor(FilterType filter) {
    return switch (filter) {
      FilterType.original => Icons.image_outlined,
      FilterType.magicColor => Icons.auto_fix_high_rounded,
      FilterType.grayscale => Icons.gradient_rounded,
      FilterType.bw => Icons.contrast_rounded,
      FilterType.lighten => Icons.wb_sunny_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        itemCount: FilterType.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: (context, index) {
          final item = FilterType.values[index];
          return GlassPillButton(
            label: item.label,
            icon: _iconFor(item),
            selected: item == selected,
            onTap: () => onChanged(item),
          );
        },
      ),
    );
  }
}
