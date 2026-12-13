/// Target PDF page dimensions.
enum PdfPageSize {
  a4('A4'),
  letter('Letter'),
  fitImage('Fit Image');

  const PdfPageSize(this.label);
  final String label;

  static PdfPageSize fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return PdfPageSize.a4;
  }
}

/// PDF JPEG re-compression preset balancing file size and clarity.
enum PdfQuality {
  small('Small', 1600, 68),
  medium('Medium', 2400, 85),
  best('Best', 0, 95);

  const PdfQuality(this.label, this.maxSide, this.jpegQuality);

  final String label;

  /// Longest edge limit in pixels; 0 keeps original resolution.
  final int maxSide;
  final int jpegQuality;

  static PdfQuality fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return PdfQuality.medium;
  }
}
