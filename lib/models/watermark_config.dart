import 'package:flutter/foundation.dart';

/// Configuration parameters for single or tiled text watermarks applied to pages.
@immutable
class WatermarkConfig {
  const WatermarkConfig({
    this.text = 'CONFIDENTIAL',
    this.opacity = 0.22,
    this.fontSize = 32.0,
    this.colorValue = 0xFF1B1F3B,
    this.angleDegrees = -32.0,
    this.tiled = true,
  });

  static const List<int> presetColors = <int>[
    0xFF1B1F3B, // Deep navy
    0xFF2F5BFF, // Royal blue
    0xFFFF6B4A, // Coral accent
    0xFF64748B, // Cool slate gray
  ];

  final String text;
  final double opacity;
  final double fontSize;
  final int colorValue;
  final double angleDegrees;
  final bool tiled;

  WatermarkConfig copyWith({
    String? text,
    double? opacity,
    double? fontSize,
    int? colorValue,
    double? angleDegrees,
    bool? tiled,
  }) {
    return WatermarkConfig(
      text: text ?? this.text,
      opacity: opacity ?? this.opacity,
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      angleDegrees: angleDegrees ?? this.angleDegrees,
      tiled: tiled ?? this.tiled,
    );
  }
}
