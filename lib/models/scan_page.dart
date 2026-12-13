import '../scanner/geometry.dart';
import 'filter_type.dart';

/// A single scanned page with source, processed output, and enhancement parameters.
class ScanPage {
  const ScanPage({
    required this.id,
    required this.originalPath,
    required this.processedPath,
    required this.thumbPath,
    required this.quad,
    this.filter = FilterType.magicColor,
    this.rotation = 0,
    this.brightness = 0.0,
    this.contrast = 1.0,
  });

  factory ScanPage.fromJson(Map<String, dynamic> json) {
    return ScanPage(
      id: json['id'] as String,
      originalPath: json['originalPath'] as String,
      processedPath: json['processedPath'] as String,
      thumbPath: json['thumbPath'] as String,
      quad: Quad.fromJson(json['quad'] as List<dynamic>),
      filter: FilterType.fromName(json['filter'] as String?),
      rotation: (json['rotation'] as num?)?.toInt() ?? 0,
      brightness: (json['brightness'] as num?)?.toDouble() ?? 0.0,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 1.0,
    );
  }

  final String id;
  final String originalPath;
  final String processedPath;
  final String thumbPath;
  final Quad quad;
  final FilterType filter;
  final int rotation;
  final double brightness;
  final double contrast;

  ScanPage copyWith({
    String? id,
    String? originalPath,
    String? processedPath,
    String? thumbPath,
    Quad? quad,
    FilterType? filter,
    int? rotation,
    double? brightness,
    double? contrast,
  }) {
    return ScanPage(
      id: id ?? this.id,
      originalPath: originalPath ?? this.originalPath,
      processedPath: processedPath ?? this.processedPath,
      thumbPath: thumbPath ?? this.thumbPath,
      quad: quad ?? this.quad,
      filter: filter ?? this.filter,
      rotation: rotation ?? this.rotation,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalPath': originalPath,
        'processedPath': processedPath,
        'thumbPath': thumbPath,
        'quad': quad.toJson(),
        'filter': filter.name,
        'rotation': rotation,
        'brightness': brightness,
        'contrast': contrast,
      };
}
