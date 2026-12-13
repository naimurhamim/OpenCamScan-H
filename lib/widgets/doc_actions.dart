import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_folder.dart';
import '../providers/documents_provider.dart';
import '../screens/document_detail_screen.dart';
import '../theme/app_tokens.dart';
import 'export_sheet.dart';
import 'glass_surface.dart';

/// Opens [DocumentDetailScreen] for [doc].
Future<void> openDocumentDetail(BuildContext context, ScanDocument doc) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => DocumentDetailScreen(
        documentId: doc.id,
        onExportRequested: showExportSheet,
      ),
    ),
  );
}

/// Shows the single-document context menu (Rename, Move to Folder, Export, Share, Delete).
Future<void> showDocumentMenuSheet(BuildContext context, ScanDocument doc) {
  final colors = context.appColors;
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetCtx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: GlassContainer(
            blur: 18,
            elevated: true,
            borderRadius: AppRadius.xl,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.edit_rounded),
                  title: const Text('Rename'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(showRenameDocumentDialog(context, doc));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.drive_file_move_outlined),
                  title: const Text('Move to Folder'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(showMoveToFolderSheet(context, [doc.id]));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf_rounded),
                  title: const Text('Export PDF / JPG'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(showExportSheet(context, doc));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.share_rounded),
                  title: const Text('Share'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(showExportSheet(context, doc));
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: colors.danger,
                  ),
                  title: Text(
                    'Delete',
                    style: TextStyle(color: colors.danger),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(showConfirmDeleteDocsDialog(context, [doc]));
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Prompts the user for a text value (document title or folder name).
Future<String?> _showNameDialog(
  BuildContext context, {
  required String title,
  required String hint,
  String initialText = '',
  String confirmLabel = 'Save',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NameInputDialog(
      title: title,
      hint: hint,
      initialText: initialText,
      confirmLabel: confirmLabel,
    ),
  );
}

class _NameInputDialog extends StatefulWidget {
  const _NameInputDialog({
    required this.title,
    required this.hint,
    required this.initialText,
    required this.confirmLabel,
  });

  final String title;
  final String hint;
  final String initialText;
  final String confirmLabel;

  @override
  State<_NameInputDialog> createState() => _NameInputDialogState();
}

class _NameInputDialogState extends State<_NameInputDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.of(context).pop(v),
        decoration: InputDecoration(hintText: widget.hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

Future<void> showRenameDocumentDialog(
  BuildContext context,
  ScanDocument doc,
) async {
  final updated = await _showNameDialog(
    context,
    title: 'Rename Document',
    hint: 'Document name',
    initialText: doc.title,
  );
  if (updated != null && context.mounted) {
    await context.read<DocumentsProvider>().renameDocument(doc.id, updated);
  }
}

/// Prompts to create a new local folder (or rename an existing one).
Future<ScanFolder?> showCreateFolderDialog(
  BuildContext context, {
  ScanFolder? existingFolder,
}) async {
  final isRename = existingFolder != null;
  final name = await _showNameDialog(
    context,
    title: isRename ? 'Rename Folder' : 'Create Folder',
    hint: 'Folder name',
    initialText: existingFolder?.name ?? '',
    confirmLabel: isRename ? 'Save' : 'Create',
  );
  if (name == null || name.trim().isEmpty || !context.mounted) return null;

  final provider = context.read<DocumentsProvider>();
  if (isRename) {
    await provider.renameFolder(existingFolder.id, name);
    return provider.findFolderById(existingFolder.id);
  }
  return provider.createFolder(name);
}

Future<void> showConfirmDeleteDocsDialog(
  BuildContext context,
  List<ScanDocument> docs,
) async {
  if (docs.isEmpty) return;
  final isSingle = docs.length == 1;
  final doc = docs.first;
  final message = isSingle
      ? 'Delete "${doc.title}" and all ${doc.pages.length} page(s) permanently?'
      : 'Delete ${docs.length} selected documents and all their pages permanently?';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(isSingle ? 'Delete Document?' : 'Delete Documents?'),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    await context
        .read<DocumentsProvider>()
        .deleteDocuments(docs.map((d) => d.id));
  }
}

Future<void> showConfirmDeleteFolderDialog(
  BuildContext context,
  ScanFolder folder,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete Folder?'),
      content: Text(
        'Remove "${folder.name}"? Documents inside will stay safely in All.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    await context.read<DocumentsProvider>().deleteFolder(folder.id);
  }
}

/// Bottom sheet letting the user move one or more documents into a folder or back to All.
Future<void> showMoveToFolderSheet(
  BuildContext context,
  Iterable<String> docIds,
) {
  final idList = docIds.toList(growable: false);
  if (idList.isEmpty) return Future.value();

  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetCtx) {
      final folders = sheetCtx.watch<DocumentsProvider>().folders;
      final colors = sheetCtx.appColors;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: GlassContainer(
            blur: 18,
            elevated: true,
            borderRadius: AppRadius.xl,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    AppSpacing.xs,
                  ),
                  child: Text(
                    'Move to Folder',
                    style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.folder_open_rounded, color: colors.primary),
                  title: const Text('Root (All Documents)'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(
                      context
                          .read<DocumentsProvider>()
                          .moveDocumentsToFolder(idList, null),
                    );
                  },
                ),
                for (final folder in folders)
                  ListTile(
                    leading: Icon(Icons.folder_rounded, color: colors.sunny),
                    title: Text(folder.name),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      unawaited(
                        context
                            .read<DocumentsProvider>()
                            .moveDocumentsToFolder(idList, folder.id),
                      );
                    },
                  ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.create_new_folder_outlined,
                    color: colors.primary,
                  ),
                  title: const Text('Create New Folder'),
                  onTap: () async {
                    final created = await showCreateFolderDialog(sheetCtx);
                    if (created != null && sheetCtx.mounted) {
                      Navigator.of(sheetCtx).pop();
                      if (context.mounted) {
                        await context
                            .read<DocumentsProvider>()
                            .moveDocumentsToFolder(idList, created.id);
                      }
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Lets the user select a document before opening PDF or JPG export.
Future<void> showDocumentPickerForExport(
  BuildContext context, {
  required ExportFormat format,
}) async {
  final docs = context.read<DocumentsProvider>().documents;
  final nonEmpty = docs.where((d) => d.pages.isNotEmpty).toList(growable: false);
  if (nonEmpty.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Scan or import a document first.')),
    );
    return;
  }
  if (nonEmpty.length == 1) {
    await showExportSheet(context, nonEmpty.first, initialFormat: format);
    return;
  }

  final picked = await showModalBottomSheet<ScanDocument>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) {
      final colors = sheetCtx.appColors;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: GlassContainer(
            blur: 18,
            elevated: true,
            borderRadius: AppRadius.xl,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.65,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    child: Text(
                      format == ExportFormat.pdf
                          ? 'Choose Document for PDF'
                          : 'Choose Document for JPG',
                      style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: nonEmpty.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        final doc = nonEmpty[index];
                        return ListTile(
                          leading: Icon(
                            format == ExportFormat.pdf
                                ? Icons.picture_as_pdf_rounded
                                : Icons.image_rounded,
                            color: format == ExportFormat.pdf
                                ? colors.coral
                                : colors.primary,
                          ),
                          title: Text(
                            doc.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${doc.pages.length} page(s)'),
                          onTap: () => Navigator.of(sheetCtx).pop(doc),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  if (picked != null && context.mounted) {
    await showExportSheet(context, picked, initialFormat: format);
  }
}
