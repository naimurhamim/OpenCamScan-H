import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../providers/documents_provider.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/glass_surface.dart';
import '../widgets/simple_button_group.dart';

/// 30-day Trash bin listing soft-deleted documents with Restore and Delete Forever actions.
class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  final Set<String> _selectedIds = {};

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _restoreDocs(List<ScanDocument> docs) async {
    if (docs.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await context
        .read<DocumentsProvider>()
        .restoreDocuments(docs.map((d) => d.id));
    if (!mounted) return;
    setState(() => _selectedIds.clear());
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          docs.length == 1
              ? 'Restored "${docs.first.title}"'
              : 'Restored ${docs.length} documents',
        ),
      ),
    );
  }

  Future<void> _deleteForever(List<ScanDocument> docs) async {
    final deleted = await showConfirmPermanentDeleteDialog(context, docs);
    if (deleted && mounted) {
      setState(() => _selectedIds.removeAll(docs.map((d) => d.id)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final provider = context.watch<DocumentsProvider>();
    final trashed = provider.trashedDocuments;

    final validIds = trashed.map((d) => d.id).toSet();
    _selectedIds.removeWhere((id) => !validIds.contains(id));
    final selecting = _selectedIds.isNotEmpty;

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.maxContentWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.lg,
                      AppSpacing.sm,
                    ),
                    child: Row(
                      children: [
                        GlassCircleButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Back',
                          size: 40,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Trash',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '${trashed.length} ${trashed.length == 1 ? 'document' : 'documents'}',
                                style: textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (trashed.isNotEmpty)
                          SimpleBadgeButton(
                            icon: Icons.delete_sweep_outlined,
                            label: 'Empty',
                            destructive: true,
                            onTap: () => unawaited(
                              showConfirmEmptyTrashDialog(context),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    child: GlassContainer(
                      borderRadius: AppRadius.md,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              'Deleted documents stay here for 30 days before permanent removal.',
                              style: textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (selecting)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        AppSpacing.xs,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${_selectedIds.length} selected',
                            style: textTheme.labelLarge?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          SimpleButtonGroup(
                            items: [
                              SimpleButtonItem(
                                icon: Icons.undo_rounded,
                                label: 'Restore',
                                onTap: () {
                                  final chosen = trashed
                                      .where((d) => _selectedIds.contains(d.id))
                                      .toList(growable: false);
                                  unawaited(_restoreDocs(chosen));
                                },
                              ),
                              SimpleButtonItem(
                                icon: Icons.delete_outline_rounded,
                                label: 'Delete Forever',
                                destructive: true,
                                onTap: () {
                                  final chosen = trashed
                                      .where((d) => _selectedIds.contains(d.id))
                                      .toList(growable: false);
                                  unawaited(_deleteForever(chosen));
                                },
                              ),
                              SimpleButtonItem(
                                label: 'Done',
                                onTap: () => setState(() => _selectedIds.clear()),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: trashed.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.xl),
                              child: GlassContainer(
                                elevated: true,
                                padding: const EdgeInsets.all(AppSpacing.xl),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.delete_outline_rounded,
                                      size: 42,
                                      color: colors.textSecondary,
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    Text(
                                      'Trash is empty',
                                      style: textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.xs),
                                    Text(
                                      'Documents you delete will appear here for 30 days.',
                                      textAlign: TextAlign.center,
                                      style: textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.md,
                              AppSpacing.lg,
                              AppSpacing.xl,
                            ),
                            itemCount: trashed.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: AppSpacing.sm),
                            itemBuilder: (context, index) {
                              final doc = trashed[index];
                              return _TrashedDocCard(
                                document: doc,
                                selected: _selectedIds.contains(doc.id),
                                onToggleSelect: () => _toggleSelection(doc.id),
                                onRestore: () => unawaited(_restoreDocs([doc])),
                                onDeleteForever: () =>
                                    unawaited(_deleteForever([doc])),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrashedDocCard extends StatelessWidget {
  const _TrashedDocCard({
    required this.document,
    required this.selected,
    required this.onToggleSelect,
    required this.onRestore,
    required this.onDeleteForever,
  });

  final ScanDocument document;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final checkFill = dark ? const Color(0xFFF4F6FA) : const Color(0xFF14171F);
    final checkFg = dark ? const Color(0xFF090C11) : Colors.white;
    final cover = document.coverThumbPath;
    final hasCover = cover != null && File(cover).existsSync();
    final daysLeft = document.daysLeftInTrash();
    final daysLabel = daysLeft == 1 ? '1 day left' : '$daysLeft days left';

    return GlassContainer(
      elevated: true,
      borderRadius: AppRadius.lg,
      borderColor: selected ? colors.textPrimary : null,
      fillColor: selected ? colors.surfaceSubtle : null,
      onTap: onToggleSelect,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 62,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: colors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasCover
                    ? Image.file(
                        File(cover),
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                      )
                    : Icon(
                        Icons.description_outlined,
                        size: 24,
                        color: colors.textSecondary,
                      ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} • $daysLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: daysLeft <= 3 ? colors.danger : colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: selected ? checkFill : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: selected ? checkFill : colors.border,
                      width: 1.6,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: checkFg,
                        )
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          SimpleButtonGroup(
            items: [
              SimpleButtonItem(
                icon: Icons.undo_rounded,
                label: 'Restore',
                onTap: onRestore,
              ),
              SimpleButtonItem(
                icon: Icons.delete_outline_rounded,
                label: 'Delete Forever',
                destructive: true,
                onTap: onDeleteForever,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
