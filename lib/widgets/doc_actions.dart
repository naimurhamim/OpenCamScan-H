import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_folder.dart';
import '../providers/documents_provider.dart';
import '../screens/document_detail_screen.dart';
import '../screens/page_sign_screen.dart';
import '../screens/trash_screen.dart';
import '../screens/watermark_screen.dart';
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

/// Opens [TrashScreen] showing recently deleted documents with 30-day retention.
Future<void> openTrashScreen(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const TrashScreen()),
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

Future<bool> _confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = true,
}) async {
  final colors = context.appColors;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: colors.danger,
                  foregroundColor: Colors.white,
                )
              : null,
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Confirms moving [docs] into 30-day Trash and offers one-tap Undo.
/// Returns `true` if the user confirmed moving the documents to Trash.
Future<bool> showConfirmDeleteDocsDialog(
  BuildContext context,
  List<ScanDocument> docs,
) async {
  if (docs.isEmpty) return false;
  final isSingle = docs.length == 1;
  final doc = docs.first;
  final message = isSingle
      ? 'Move "${doc.title}" to Trash? It will be permanently deleted after 30 days.'
      : 'Move ${docs.length} selected documents to Trash? They will be permanently deleted after 30 days.';

  final provider = context.read<DocumentsProvider>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await _confirmDialog(
    context,
    title: 'Move to Trash?',
    message: message,
    confirmLabel: 'Move to Trash',
  );
  if (!ok) return false;

  final ids = docs.map((d) => d.id).toList(growable: false);
  await provider.deleteDocuments(ids);
  messenger?.showSnackBar(
    SnackBar(
      content: const Text('Moved to Trash (30 days)'),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => unawaited(provider.restoreDocuments(ids)),
      ),
    ),
  );
  return true;
}

/// Confirms permanently deleting [docs] from Trash (cannot be undone).
Future<bool> showConfirmPermanentDeleteDialog(
  BuildContext context,
  List<ScanDocument> docs,
) async {
  if (docs.isEmpty) return false;
  final isSingle = docs.length == 1;
  final message = isSingle
      ? 'Permanently delete "${docs.first.title}"? This cannot be undone.'
      : 'Permanently delete ${docs.length} selected documents? This cannot be undone.';

  final provider = context.read<DocumentsProvider>();
  final ok = await _confirmDialog(
    context,
    title: isSingle ? 'Delete Forever?' : 'Delete Forever?',
    message: message,
    confirmLabel: 'Delete Forever',
  );
  if (!ok) return false;

  await provider.permanentlyDeleteDocuments(docs.map((d) => d.id));
  return true;
}

/// Confirms permanently deleting all items currently in Trash.
Future<bool> showConfirmEmptyTrashDialog(BuildContext context) async {
  final provider = context.read<DocumentsProvider>();
  final count = provider.trashedCount;
  if (count == 0) return false;

  final ok = await _confirmDialog(
    context,
    title: 'Empty Trash?',
    message:
        'Permanently delete all $count item(s) in Trash? This cannot be undone.',
    confirmLabel: 'Empty Trash',
  );
  if (!ok) return false;

  await provider.emptyTrash();
  return true;
}

/// Confirms deleting [folder], preserving documents inside Root. Returns `true` if deleted.
Future<bool> showConfirmDeleteFolderDialog(
  BuildContext context,
  ScanFolder folder,
) async {
  final provider = context.read<DocumentsProvider>();
  final ok = await _confirmDialog(
    context,
    title: 'Delete Folder?',
    message:
        'Remove "${folder.name}"? Documents inside will stay safely in All.',
    confirmLabel: 'Delete',
  );
  if (!ok) return false;
  await provider.deleteFolder(folder.id);
  return true;
}

/// Bottom sheet letting the user move one or more documents into a folder or back to All.
/// Returns `true` if the documents were moved to a selected destination.
Future<bool> showMoveToFolderSheet(
  BuildContext context,
  Iterable<String> docIds,
) async {
  final idList = docIds.toList(growable: false);
  if (idList.isEmpty) return false;

  final provider = context.read<DocumentsProvider>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final target =
      await showModalBottomSheet<({String? folderId, String targetName})>(
    context: context,
    isScrollControlled: true,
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
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.7,
              ),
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
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        ListTile(
                          leading: Icon(
                            Icons.folder_open_rounded,
                            color: colors.textPrimary,
                          ),
                          title: const Text('Root (All Documents)'),
                          onTap: () => Navigator.of(sheetCtx).pop(
                            (folderId: null, targetName: 'All Documents'),
                          ),
                        ),
                        for (final folder in folders)
                          ListTile(
                            leading: Icon(
                              Icons.folder_rounded,
                              color: colors.textPrimary,
                            ),
                            title: Text(folder.name),
                            onTap: () => Navigator.of(sheetCtx).pop(
                              (folderId: folder.id, targetName: folder.name),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.create_new_folder_outlined,
                      color: colors.textPrimary,
                    ),
                    title: const Text('Create New Folder'),
                    onTap: () async {
                      final created = await showCreateFolderDialog(sheetCtx);
                      if (created != null && sheetCtx.mounted) {
                        Navigator.of(sheetCtx).pop(
                          (folderId: created.id, targetName: created.name),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  if (target == null) return false;

  await provider.moveDocumentsToFolder(idList, target.folderId);
  messenger?.showSnackBar(
    SnackBar(
      content: Text(
        'Moved ${idList.length == 1 ? '1 document' : '${idList.length} documents'} to "${target.targetName}"',
      ),
    ),
  );
  return true;
}

/// Reusable picker for selecting a non-empty local document.
/// Automatically selects the only available document when only one exists.
Future<ScanDocument?> showDocumentPicker(
  BuildContext context, {
  required String title,
  required IconData icon,
  Color? iconColor,
}) async {
  final docs = context.read<DocumentsProvider>().documents;
  final nonEmpty = docs.where((d) => d.pages.isNotEmpty).toList(growable: false);
  if (nonEmpty.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Scan or import a document first.')),
    );
    return null;
  }
  if (nonEmpty.length == 1) {
    return nonEmpty.first;
  }

  return showModalBottomSheet<ScanDocument>(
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
                      title,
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
                            icon,
                            color: iconColor ?? colors.textPrimary,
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
}

/// Returns a chosen 0-based page index for [doc], skipping the sheet on single-page docs.
Future<int?> showPagePickerIfNeeded(
  BuildContext context,
  ScanDocument doc, {
  required String title,
}) async {
  if (doc.pages.isEmpty) return null;
  if (doc.pages.length == 1) return 0;

  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) {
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
                      title,
                      style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: doc.pages.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        final page = doc.pages[index];
                        final hasThumb = File(page.thumbPath).existsSync();
                        return ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: hasThumb
                                ? Image.file(
                                    File(page.thumbPath),
                                    key: ValueKey(
                                      '${page.thumbPath}-${doc.updatedAt.microsecondsSinceEpoch}',
                                    ),
                                    width: 36,
                                    height: 46,
                                    fit: BoxFit.cover,
                                  )
                                : const SizedBox(
                                    width: 36,
                                    height: 46,
                                    child: Icon(Icons.description_outlined),
                                  ),
                          ),
                          title: Text('Page ${index + 1}'),
                          subtitle: Text(page.filter.label),
                          onTap: () => Navigator.of(sheetCtx).pop(index),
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
}

/// Prompts user to choose a document and page, then opens [PageSignScreen].
Future<void> launchSignTool(BuildContext context) async {
  final doc = await showDocumentPicker(
    context,
    title: 'Choose Document to Sign',
    icon: Icons.draw_rounded,
  );
  if (doc == null || !context.mounted) return;

  final pageIndex = await showPagePickerIfNeeded(
    context,
    doc,
    title: 'Choose Page to Sign',
  );
  if (pageIndex == null ||
      pageIndex < 0 ||
      pageIndex >= doc.pages.length ||
      !context.mounted) {
    return;
  }

  await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => PageSignScreen(
        document: doc,
        page: doc.pages[pageIndex],
      ),
    ),
  );
}

/// Prompts user to choose a document, then opens [WatermarkScreen].
Future<void> launchWatermarkTool(BuildContext context) async {
  final colors = context.appColors;
  final doc = await showDocumentPicker(
    context,
    title: 'Choose Document for Watermark',
    icon: Icons.branding_watermark_rounded,
    iconColor: colors.textPrimary,
  );
  if (doc == null || !context.mounted) return;

  await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => WatermarkScreen(document: doc),
    ),
  );
}

/// Lets the user select a document before opening PDF or JPG export.
Future<void> showDocumentPickerForExport(
  BuildContext context, {
  required ExportFormat format,
}) async {
  final colors = context.appColors;
  final picked = await showDocumentPicker(
    context,
    title: format == ExportFormat.pdf
        ? 'Choose Document for PDF'
        : 'Choose Document for JPG',
    icon: format == ExportFormat.pdf
        ? Icons.picture_as_pdf_rounded
        : Icons.image_rounded,
    iconColor: colors.textPrimary,
  );

  if (picked != null && context.mounted) {
    await showExportSheet(context, picked, initialFormat: format);
  }
}
