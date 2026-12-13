import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/services/camscanner_import_service.dart';

void main() {
  group('parseCamScannerDate', () {
    test('parses MM-DD-YYYY HH.mm timestamp from CamScanner image and PDF names', () {
      expect(
        parseCamScannerDate('CamScanner 07-09-2026 14.57_2.jpg'),
        DateTime(2026, 7, 9, 14, 57),
      );
      expect(
        parseCamScannerDate('CamScanner 10-12-2026 13.05.pdf'),
        DateTime(2026, 10, 12, 13, 5),
      );
    });

    test('parses DD-MM-YYYY when first group exceeds 12 and YYYY-MM-DD', () {
      expect(
        parseCamScannerDate('Doc 22-11-2026 10.35.pdf'),
        DateTime(2026, 11, 22, 10, 35),
      );
      expect(
        parseCamScannerDate('Scan 2026-08-19 09:42:10.jpg'),
        DateTime(2026, 8, 19, 9, 42, 10),
      );
    });

    test('falls back to file modified timestamp when filename has no full timestamp', () {
      final mod = DateTime(2026, 7, 9, 13, 52);
      expect(
        parseCamScannerDate('scholarship-2026.jpg', fallback: mod),
        mod,
      );
    });
  });

  group('groupImportCandidates', () {
    test('keeps each PDF as one group and only merges multi-page image sets', () {
      final mod = DateTime(2026, 7, 9, 13, 52);
      final groups = groupImportCandidates([
        ImportCandidate(
          path: '/tmp/CamScanner 10-12-2026 13.05.pdf',
          name: 'CamScanner 10-12-2026 13.05.pdf',
          mimeType: 'application/pdf',
          lastModified: mod,
        ),
        ImportCandidate(
          path: '/tmp/Notes_2.jpg',
          name: 'Notes_2.jpg',
          mimeType: 'image/jpeg',
          lastModified: mod,
        ),
        ImportCandidate(
          path: '/tmp/Notes_1.jpg',
          name: 'Notes_1.jpg',
          mimeType: 'image/jpeg',
          lastModified: mod,
        ),
        ImportCandidate(
          path: '/tmp/CamScanner 07-09-2026 14.57_2.jpg',
          name: 'CamScanner 07-09-2026 14.57_2.jpg',
          mimeType: 'image/jpeg',
          lastModified: mod,
        ),
        ImportCandidate(
          path: '/tmp/scholarship-2026.jpg',
          name: 'scholarship-2026.jpg',
          mimeType: 'image/jpeg',
          lastModified: mod,
        ),
      ]);

      expect(groups, hasLength(4));

      final pdfGroup = groups.firstWhere((g) => g.isPdf);
      expect(pdfGroup.title, 'CamScanner 10-12-2026 13.05');
      expect(pdfGroup.timestamp, DateTime(2026, 10, 12, 13, 5));

      final mergedNotes = groups.firstWhere((g) => g.title == 'Notes');
      expect(mergedNotes.files.map((f) => f.name), ['Notes_1.jpg', 'Notes_2.jpg']);

      final singleWithSuffix = groups.firstWhere(
        (g) => g.title == 'CamScanner 07-09-2026 14.57_2',
      );
      expect(singleWithSuffix.files, hasLength(1));

      final scholarship = groups.firstWhere((g) => g.title == 'scholarship-2026');
      expect(scholarship.timestamp, mod);
    });
  });
}
