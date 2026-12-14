import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../models/scan_folder.dart';
import '../providers/documents_provider.dart';
import '../services/scan_flow.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/doc_card.dart';
import '../widgets/doc_list_tile.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import '../widgets/simple_button_group.dart';

enum _FilesSortMode { dateDesc, nameAsc }

/// CamScanner-style Files tab with local folders, Import cards, sort, List/Grid toggle,
/// and multi-select Move/Delete operations.
class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, this.onActiveFolderChanged});

  final ValueChanged<String?>? onActiveFolderChanged;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _selectedFolderId;
  _FilesSortMode _sortMode = _FilesSortMode.dateDesc;
  bool _isGridView = false;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setSelectedFolder(String? folderId) {
    setState(() {
      _selectedFolderId = folderId;
      _selectedIds.clear();
      _selectionMode = false;
    });
    widget.onActiveFolderChanged?.call(folderId);
  }

  List<ScanDocument> _filteredDocs(List<ScanDocument> source) {
    final q = _query.trim().toLowerCase();
    final filtered = source.where((d) {
      if (_selectedFolderId != null && d.folderId != _selectedFolderId) {
        return false;
      }
      if (q.isNotEmpty && !d.title.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();

    switch (_sortMode) {
      case _FilesSortMode.dateDesc:
        filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case _FilesSortMode.nameAsc:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
    }
    return filtered;
  }

  void _toggleDocSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _showFolderPickerSheet(DocumentsProvider provider) async {
    final colors = context.appColors;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final folders = sheetCtx.watch<DocumentsProvider>().folders;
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
                        'Select Folder',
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
                              Icons.folder_copy_rounded,
                              color: colors.textPrimary,
                            ),
                            title: Text('All (${provider.documents.length})'),
                            trailing: _selectedFolderId == null
                                ? Icon(
                                    Icons.check_rounded,
                                    color: colors.textPrimary,
                                  )
                                : null,
                            onTap: () {
                              Navigator.of(sheetCtx).pop();
                              _setSelectedFolder(null);
                            },
                          ),
                          for (final folder in folders)
                            ListTile(
                              leading: Icon(
                                Icons.folder_rounded,
                                color: colors.textPrimary,
                              ),
                              title: Text(
                                '${folder.name} (${provider.countDocumentsInFolder(folder.id)})',
                              ),
                              trailing: _selectedFolderId == folder.id
                                  ? Icon(
                                      Icons.check_rounded,
                                      color: colors.textPrimary,
                                    )
                                  : IconButton(
                                      icon: const Icon(Icons.more_horiz_rounded),
                                      onPressed: () {
                                        Navigator.of(sheetCtx).pop();
                                        unawaited(_showFolderMenu(folder));
                                      },
                                    ),
                              onTap: () {
                                Navigator.of(sheetCtx).pop();
                                _setSelectedFolder(folder.id);
                              },
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.danger,
                      ),
                      title: Text('Trash (${provider.trashedCount})'),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        unawaited(openTrashScreen(context));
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
  }

  Future<void> _showFolderMenu(ScanFolder folder) async {
    final colors = context.appColors;
    await showModalBottomSheet<void>(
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
                    title: const Text('Rename Folder'),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      unawaited(
                        showCreateFolderDialog(
                          context,
                          existingFolder: folder,
                        ),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: colors.danger,
                    ),
                    title: Text(
                      'Delete Folder',
                      style: TextStyle(color: colors.danger),
                    ),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final deleted = await showConfirmDeleteFolderDialog(
                        context,
                        folder,
                      );
                      if (deleted &&
                          _selectedFolderId == folder.id &&
                          mounted) {
                        _setSelectedFolder(null);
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

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final provider = context.watch<DocumentsProvider>();

    if (_selectedFolderId != null &&
        provider.findFolderById(_selectedFolderId) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setSelectedFolder(null);
      });
    }

    final activeFolder = provider.findFolderById(_selectedFolderId);
    final docs = _filteredDocs(provider.documents);
    final folders = provider.folders;
    final showFolders =
        _selectedFolderId == null && _query.trim().isEmpty && folders.isNotEmpty;

    final validIds = docs.map((d) => d.id).toSet();
    _selectedIds.removeWhere((id) => !validIds.contains(id));
    final isSelecting = _selectionMode || _selectedIds.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              if (activeFolder != null) ...[
                GlassCircleButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'All Files',
                  size: 40,
                  onTap: () => _setSelectedFolder(null),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  activeFolder?.name ?? 'Files',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Search...',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 10,
                    ),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: _QuickFolderActionCard(
                  icon: Icons.drive_folder_upload_rounded,
                  label: 'Import Files',
                  tintColor: colors.textPrimary,
                  onTap: () => unawaited(runBulkImportWithProgress(context)),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _QuickFolderActionCard(
                  icon: Icons.photo_library_rounded,
                  label: 'Import Images',
                  tintColor: colors.textPrimary,
                  onTap: () => unawaited(
                    ScanFlow.startGalleryImport(
                      context,
                      targetFolderId: _selectedFolderId,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _QuickFolderActionCard(
                  icon: Icons.create_new_folder_rounded,
                  label: 'Create Folder',
                  tintColor: colors.textPrimary,
                  onTap: () => unawaited(showCreateFolderDialog(context)),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    onTap: () => unawaited(_showFolderPickerSheet(provider)),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              activeFolder == null
                                  ? 'All (${provider.documents.length})'
                                  : '${activeFolder.name} (${docs.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(Icons.arrow_drop_down_rounded, size: 22),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SimpleBadgeButton(
                icon: Icons.delete_outline_rounded,
                label: 'Trash',
                badgeCount:
                    provider.trashedCount > 0 ? provider.trashedCount : null,
                height: 36,
                onTap: () => unawaited(openTrashScreen(context)),
              ),
              const SizedBox(width: AppSpacing.xs),
              SimpleButtonGroup(
                expand: false,
                height: 36,
                items: [
                  SimpleButtonItem(
                    tooltip: _sortMode == _FilesSortMode.dateDesc
                        ? 'Sorted by date (tap for name)'
                        : 'Sorted by name (tap for date)',
                    icon: Icons.swap_vert_rounded,
                    onTap: () {
                      setState(() {
                        _sortMode = _sortMode == _FilesSortMode.dateDesc
                            ? _FilesSortMode.nameAsc
                            : _FilesSortMode.dateDesc;
                      });
                    },
                  ),
                  SimpleButtonItem(
                    tooltip: _isGridView ? 'List view' : 'Grid view',
                    icon: _isGridView
                        ? Icons.view_list_rounded
                        : Icons.grid_view_rounded,
                    selected: _isGridView,
                    onTap: () => setState(() => _isGridView = !_isGridView),
                  ),
                  SimpleButtonItem(
                    tooltip: isSelecting ? 'Done selecting' : 'Select multiple',
                    icon: Icons.checklist_rounded,
                    selected: isSelecting,
                    onTap: () {
                      setState(() {
                        _selectionMode = !isSelecting;
                        if (!_selectionMode) _selectedIds.clear();
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        if (isSelecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  SimpleBadgeButton(
                    label: '${_selectedIds.length} selected',
                    height: 36,
                    onTap: () {},
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  SimpleButtonGroup(
                    expand: false,
                    height: 36,
                    items: [
                      SimpleButtonItem(
                        label:
                            _selectedIds.length == docs.length && docs.isNotEmpty
                                ? 'Clear'
                                : 'Select All',
                        onTap: () {
                          setState(() {
                            if (_selectedIds.length == docs.length) {
                              _selectedIds.clear();
                            } else {
                              _selectedIds.addAll(docs.map((d) => d.id));
                            }
                          });
                        },
                      ),
                      SimpleButtonItem(
                        icon: Icons.drive_file_move_outlined,
                        label: 'Move',
                        enabled: _selectedIds.isNotEmpty,
                        onTap: () async {
                          final moved = await showMoveToFolderSheet(
                            context,
                            _selectedIds,
                          );
                          if (moved && mounted) {
                            setState(() {
                              _selectedIds.clear();
                              _selectionMode = false;
                            });
                          }
                        },
                      ),
                      SimpleButtonItem(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete',
                        destructive: true,
                        enabled: _selectedIds.isNotEmpty,
                        onTap: () async {
                          final chosen = docs
                              .where((d) => _selectedIds.contains(d.id))
                              .toList(growable: false);
                          final deleted = await showConfirmDeleteDocsDialog(
                            context,
                            chosen,
                          );
                          if (deleted && mounted) {
                            setState(() {
                              _selectedIds.clear();
                              _selectionMode = false;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: provider.loading
              ? const Center(child: CircularProgressIndicator())
              : (!showFolders && docs.isEmpty)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xl,
                          0,
                          AppSpacing.xl,
                          AppLayout.navClearance,
                        ),
                        child: GlassContainer(
                          elevated: true,
                          padding: const EdgeInsets.all(AppSpacing.xl),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                activeFolder != null
                                    ? Icons.folder_open_rounded
                                    : Icons.description_outlined,
                                size: 42,
                                color: colors.textPrimary,
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Text(
                                activeFolder != null
                                    ? 'No documents in "${activeFolder.name}"'
                                    : _query.trim().isNotEmpty
                                        ? 'No matching documents'
                                        : 'No files yet',
                                textAlign: TextAlign.center,
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : CustomScrollView(
                      slivers: [
                        if (showFolders)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.xs,
                              AppSpacing.lg,
                              AppSpacing.sm,
                            ),
                            sliver: SliverList.separated(
                              itemCount: folders.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: AppSpacing.sm),
                              itemBuilder: (context, idx) {
                                final folder = folders[idx];
                                final count =
                                    provider.countDocumentsInFolder(folder.id);
                                return GlassContainer(
                                  elevated: true,
                                  borderRadius: AppRadius.lg,
                                  onTap: () => _setSelectedFolder(folder.id),
                                  onLongPress: () =>
                                      unawaited(_showFolderMenu(folder)),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.md,
                                    vertical: AppSpacing.md,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          color: Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? const Color(0xFF141820)
                                              : const Color(0xFFF5F7FA),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border:
                                              Border.all(color: colors.border),
                                        ),
                                        child: Icon(
                                          Icons.folder_rounded,
                                          color: colors.textPrimary,
                                          size: 22,
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              folder.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style:
                                                  textTheme.titleSmall?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              '$count ${count == 1 ? 'document' : 'documents'}',
                                              style: textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.more_vert_rounded),
                                        onPressed: () =>
                                            unawaited(_showFolderMenu(folder)),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        if (_isGridView)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.xs,
                              AppSpacing.lg,
                              AppLayout.navClearance,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: AppSpacing.md,
                                mainAxisSpacing: AppSpacing.md,
                                childAspectRatio: 0.76,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  final doc = docs[index];
                                  return DocCard(
                                    document: doc,
                                    selected: _selectedIds.contains(doc.id),
                                    showSelectionCheckbox: isSelecting,
                                    onTap: isSelecting
                                        ? () => _toggleDocSelection(doc.id)
                                        : () => unawaited(
                                              openDocumentDetail(context, doc),
                                            ),
                                    onMore: () => unawaited(
                                      showDocumentMenuSheet(context, doc),
                                    ),
                                  );
                                },
                                childCount: docs.length,
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.xs,
                              AppSpacing.lg,
                              AppLayout.navClearance,
                            ),
                            sliver: SliverList.separated(
                              itemCount: docs.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: AppSpacing.sm),
                              itemBuilder: (context, index) {
                                final doc = docs[index];
                                final folder =
                                    provider.findFolderById(doc.folderId);
                                return DocListTile(
                                  document: doc,
                                  folderName: _selectedFolderId == null
                                      ? folder?.name
                                      : null,
                                  selected: _selectedIds.contains(doc.id),
                                  onTap: isSelecting
                                      ? () => _toggleDocSelection(doc.id)
                                      : () => unawaited(
                                            openDocumentDetail(context, doc),
                                          ),
                                  onToggleSelect: () =>
                                      _toggleDocSelection(doc.id),
                                  onMore: () => unawaited(
                                    showDocumentMenuSheet(context, doc),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
        ),
      ],
    );
  }
}

class _QuickFolderActionCard extends StatelessWidget {
  const _QuickFolderActionCard({
    required this.icon,
    required this.label,
    required this.tintColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color tintColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(AppRadius.sm);
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF0D1016) : Colors.white,
        borderRadius: radius,
        border: Border.all(color: colors.border, width: 1),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22, color: tintColor),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
