import 'package:intl/intl.dart';

import 'scan_page.dart';

/// Multi-page scanned document stored locally on device.
class ScanDocument {
  static const int trashRetentionDays = 30;

  const ScanDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
    this.folderId,
    this.deletedAt,
  });

  factory ScanDocument.fromJson(Map<String, dynamic> json) {
    final rawPages = (json['pages'] as List<dynamic>?) ?? const [];
    final rawDeletedAt = json['deletedAt'] as String?;
    return ScanDocument(
      id: json['id'] as String,
      title: json['title'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      pages: rawPages
          .map((e) => ScanPage.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      folderId: json['folderId'] as String?,
      deletedAt: rawDeletedAt == null ? null : DateTime.tryParse(rawDeletedAt),
    );
  }

  static String defaultTitleFor(DateTime timestamp) {
    return 'OpenCamScan ${DateFormat('MM-dd-yyyy HH.mm').format(timestamp)}';
  }

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;
  final String? folderId;
  final DateTime? deletedAt;

  String? get coverThumbPath => pages.isEmpty ? null : pages.first.thumbPath;
  bool get isTrashed => deletedAt != null;

  int daysLeftInTrash({DateTime? now}) {
    final deleted = deletedAt;
    if (deleted == null) return trashRetentionDays;
    final current = now ?? DateTime.now();
    final expiry = deleted.add(const Duration(days: trashRetentionDays));
    if (!current.isBefore(expiry)) return 0;
    final remainingMs = expiry.difference(current).inMilliseconds;
    return (remainingMs / Duration.millisecondsPerDay)
        .ceil()
        .clamp(1, trashRetentionDays);
  }

  bool isExpiredInTrash({DateTime? now}) {
    final deleted = deletedAt;
    if (deleted == null) return false;
    final current = now ?? DateTime.now();
    final expiry = deleted.add(const Duration(days: trashRetentionDays));
    return !current.isBefore(expiry);
  }

  ScanDocument copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ScanPage>? pages,
    String? folderId,
    bool clearFolder = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return ScanDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pages: pages ?? this.pages,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'pages': pages.map((p) => p.toJson()).toList(growable: false),
        if (folderId != null) 'folderId': folderId,
        if (deletedAt != null) 'deletedAt': deletedAt!.toIso8601String(),
      };
}
