/// Local folder grouping scanned documents on device.
class ScanFolder {
  const ScanFolder({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  factory ScanFolder.fromJson(Map<String, dynamic> json) {
    return ScanFolder(
      id: json['id'] as String,
      name: json['name'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }

  final String id;
  final String name;
  final DateTime createdAt;

  ScanFolder copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
  }) {
    return ScanFolder(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
      };
}
