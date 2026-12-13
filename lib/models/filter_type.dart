/// Supported document image enhancement presets.
enum FilterType {
  original('Original'),
  magicColor('Magic Color'),
  grayscale('Grayscale'),
  bw('B&W'),
  lighten('Lighten');

  const FilterType(this.label);

  final String label;

  static FilterType fromName(String? value) {
    for (final item in values) {
      if (item.name == value) return item;
    }
    return FilterType.magicColor;
  }
}
