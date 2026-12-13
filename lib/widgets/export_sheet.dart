import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/pdf_options.dart';
import '../models/scan_document.dart';
import '../providers/settings_provider.dart';
import '../services/pdf_service.dart';
import '../theme/app_tokens.dart';
import 'glass_surface.dart';

enum ExportFormat { pdf, jpg }

/// Opens the frosted glass export sheet for a multi-page [ScanDocument].
Future<void> showExportSheet(
  BuildContext context,
  ScanDocument doc, {
  ExportFormat initialFormat = ExportFormat.pdf,
}) {
  if (doc.pages.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No pages to export.')),
    );
    return Future.value();
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => ExportSheet(
      document: doc,
      initialFormat: initialFormat,
    ),
  );
}

/// Frosted glass bottom sheet to save or share PDF / JPG exports.
class ExportSheet extends StatefulWidget {
  const ExportSheet({
    super.key,
    required this.document,
    this.initialFormat = ExportFormat.pdf,
  });

  final ScanDocument document;
  final ExportFormat initialFormat;

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  late ExportFormat _format;
  late PdfPageSize _pageSize;
  late PdfQuality _quality;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    final settings = context.read<SettingsProvider>();
    _pageSize = settings.defaultPdfPageSize;
    _quality = settings.defaultPdfQuality;
  }

  String _safeBaseName() {
    final cleaned = widget.document.title
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    return cleaned.isEmpty ? 'OpenCamScan' : cleaned;
  }

  List<String> get _pagePaths =>
      widget.document.pages.map((p) => p.processedPath).toList(growable: false);

  Future<void> _saveToDevice() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final base = _safeBaseName();
      if (_format == ExportFormat.pdf) {
        final bytes = await PdfService.generatePdfBytes(
          pagePaths: _pagePaths,
          pageSize: _pageSize,
          quality: _quality,
          title: widget.document.title,
        );
        final uri = await FilePicker.saveFile(
          dialogTitle: 'Save PDF',
          fileName: '$base.pdf',
          bytes: bytes,
          mimeType: 'application/pdf',
        );
        if (!mounted) return;
        if (uri != null) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('PDF saved successfully.')),
          );
        }
      } else {
        final images = await PdfService.encodeJpgPages(
          pagePaths: _pagePaths,
          quality: _quality,
        );
        var savedCount = 0;
        for (var i = 0; i < images.length; i++) {
          final fileName =
              images.length == 1 ? '$base.jpg' : '${base}_p${i + 1}.jpg';
          final uri = await FilePicker.saveFile(
            dialogTitle: 'Save JPG',
            fileName: fileName,
            bytes: images[i],
            mimeType: 'image/jpeg',
          );
          if (uri == null) break;
          savedCount++;
        }
        if (!mounted) return;
        if (savedCount > 0) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Saved $savedCount JPG file(s).')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final tmpDir = await getTemporaryDirectory();
      final sep = Platform.pathSeparator;
      final base = _safeBaseName();
      final files = <XFile>[];

      if (_format == ExportFormat.pdf) {
        final bytes = await PdfService.generatePdfBytes(
          pagePaths: _pagePaths,
          pageSize: _pageSize,
          quality: _quality,
          title: widget.document.title,
        );
        final outFile = File('${tmpDir.path}$sep$base.pdf');
        await outFile.writeAsBytes(bytes, flush: true);
        files.add(XFile(outFile.path, mimeType: 'application/pdf'));
      } else {
        final images = await PdfService.encodeJpgPages(
          pagePaths: _pagePaths,
          quality: _quality,
        );
        for (var i = 0; i < images.length; i++) {
          final name =
              images.length == 1 ? '$base.jpg' : '${base}_p${i + 1}.jpg';
          final outFile = File('${tmpDir.path}$sep$name');
          await outFile.writeAsBytes(images[i], flush: true);
          files.add(XFile(outFile.path, mimeType: 'image/jpeg'));
        }
      }

      if (!mounted) return;
      Navigator.of(context).pop();
      await SharePlus.instance.share(
        ShareParams(
          files: files,
          title: widget.document.title,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: GlassContainer(
          blur: 18,
          elevated: true,
          borderRadius: AppRadius.xl,
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Export Document',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${widget.document.title} • ${widget.document.pages.length} page(s)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Format', style: textTheme.labelMedium),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  GlassPillButton(
                    label: 'PDF',
                    icon: Icons.picture_as_pdf_rounded,
                    selected: _format == ExportFormat.pdf,
                    onTap: () => setState(() => _format = ExportFormat.pdf),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  GlassPillButton(
                    label: 'JPG Images',
                    icon: Icons.image_rounded,
                    selected: _format == ExportFormat.jpg,
                    onTap: () => setState(() => _format = ExportFormat.jpg),
                  ),
                ],
              ),
              if (_format == ExportFormat.pdf) ...[
                const SizedBox(height: AppSpacing.md),
                Text('Page Size', style: textTheme.labelMedium),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final size in PdfPageSize.values)
                      GlassPillButton(
                        label: size.label,
                        selected: _pageSize == size,
                        onTap: () => setState(() => _pageSize = size),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text('Quality', style: textTheme.labelMedium),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final q in PdfQuality.values)
                    GlassPillButton(
                      label: q.label,
                      selected: _quality == q,
                      onTap: () => setState(() => _quality = q),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              if (_busy)
                const Center(child: CircularProgressIndicator())
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(_saveToDevice()),
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: const Text('Save'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: NavyPillButton(
                        label: 'Share',
                        icon: Icons.share_rounded,
                        onPressed: () => unawaited(_share()),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
