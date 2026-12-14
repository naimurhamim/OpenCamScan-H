import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/update_provider.dart';
import '../services/camscanner_import_service.dart';
import '../services/scan_flow.dart';
import '../services/update_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'me_screen.dart';
import 'tools_screen.dart';

/// Top-level 4-tab CamScanner-style navigation shell (Home | Files | Tools | Me)
/// with frosted glass bottom bar, Camera FAB, update banner, and share receiver.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _selectedIndex = 0;
  String? _activeFilesFolderId;
  bool _importingShares = false;
  bool _showingUpdateDialog = false;
  UpdateProvider? _updateProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initShareReceiver());
      _maybePromptAutoUpdate();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<UpdateProvider>();
    if (!identical(_updateProvider, provider)) {
      _updateProvider?.removeListener(_onUpdateStateChanged);
      _updateProvider = provider;
      _updateProvider?.addListener(_onUpdateStateChanged);
      _maybePromptAutoUpdate();
    }
  }

  @override
  void dispose() {
    _updateProvider?.removeListener(_onUpdateStateChanged);
    CamScannerImportService.clearShareListener();
    super.dispose();
  }

  void _onUpdateStateChanged() {
    _maybePromptAutoUpdate();
  }

  void _maybePromptAutoUpdate() {
    final provider = _updateProvider;
    if (!mounted || provider == null || _showingUpdateDialog) return;
    final info = provider.availableUpdate;
    if (!provider.shouldPromptUpdateDialog || info == null) return;

    provider.markUpdateDialogPrompted();
    _showingUpdateDialog = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        await UpdateService.showUpdateAvailableDialog(context, info);
      } finally {
        _showingUpdateDialog = false;
      }
    });
  }

  Future<void> _initShareReceiver() async {
    final initial =
        await CamScannerImportService.registerAndConsumeInitialShares(
      (files) {
        if (!mounted || files.isEmpty || _importingShares) return;
        unawaited(_handleSharedFiles(files));
      },
    );
    if (mounted && initial.isNotEmpty) {
      await _handleSharedFiles(initial);
    }
  }

  Future<void> _handleSharedFiles(List<ImportCandidate> files) async {
    if (_importingShares || !mounted) return;
    _importingShares = true;
    try {
      await runBulkImportWithProgress(context, preloadedCandidates: files);
    } finally {
      _importingShares = false;
    }
  }

  void _selectTab(int index) {
    if (_selectedIndex == index) return;
    setState(() => _selectedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final updateProvider = context.watch<UpdateProvider>();
    final showFab = _selectedIndex == 0 || _selectedIndex == 1;

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.maxContentWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TopUpdateBanner(updateProvider: updateProvider),
                  Expanded(
                    child: IndexedStack(
                      index: _selectedIndex,
                      children: [
                        HomeScreen(
                          onViewAllFiles: () => _selectTab(1),
                          onOpenTools: () => _selectTab(2),
                        ),
                        FilesScreen(
                          onActiveFolderChanged: (id) {
                            _activeFilesFolderId = id;
                          },
                        ),
                        const ToolsScreen(),
                        const MeScreen(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: showFab
          ? FloatingActionButton(
              tooltip: 'Scan Document',
              shape: const CircleBorder(),
              backgroundColor:
                  dark ? const Color(0xFFF4F6FA) : const Color(0xFF14171F),
              foregroundColor: dark ? const Color(0xFF090C11) : Colors.white,
              elevation: 4,
              onPressed: () => unawaited(
                ScanFlow.startCameraScan(
                  context,
                  targetFolderId:
                      _selectedIndex == 1 ? _activeFilesFolderId : null,
                  onOpenTools: () => _selectTab(2),
                ),
              ),
              child: const Icon(Icons.camera_alt_rounded, size: 26),
            )
          : null,
      bottomNavigationBar: _FrostedBottomBar(
        selectedIndex: _selectedIndex,
        hasUpdate: updateProvider.hasUpdate,
        onSelect: _selectTab,
      ),
    );
  }
}

class _FrostedBottomBar extends StatelessWidget {
  const _FrostedBottomBar({
    required this.selectedIndex,
    required this.hasUpdate,
    required this.onSelect,
  });

  final int selectedIndex;
  final bool hasUpdate;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return GlassContainer(
      borderRadius: 0,
      blur: 12,
      elevated: true,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              _BottomNavTab(
                icon: Icons.home_outlined,
                activeIcon: Icons.home_rounded,
                label: 'Home',
                selected: selectedIndex == 0,
                onTap: () => onSelect(0),
                colors: colors,
              ),
              _BottomNavTab(
                icon: Icons.folder_copy_outlined,
                activeIcon: Icons.folder_copy_rounded,
                label: 'Files',
                selected: selectedIndex == 1,
                onTap: () => onSelect(1),
                colors: colors,
              ),
              _BottomNavTab(
                icon: Icons.grid_view_outlined,
                activeIcon: Icons.grid_view_rounded,
                label: 'Tools',
                selected: selectedIndex == 2,
                onTap: () => onSelect(2),
                colors: colors,
              ),
              _BottomNavTab(
                icon: Icons.person_outline_rounded,
                activeIcon: Icons.person_rounded,
                label: 'Me',
                selected: selectedIndex == 3,
                showDot: hasUpdate,
                onTap: () => onSelect(3),
                colors: colors,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomNavTab extends StatelessWidget {
  const _BottomNavTab({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.colors,
    this.showDot = false,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final AppColors colors;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final color = selected ? colors.textPrimary : colors.textSecondary;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 23,
                  color: color,
                ),
                if (showDot && !selected)
                  Positioned(
                    top: -2,
                    right: -4,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopUpdateBanner extends StatelessWidget {
  const _TopUpdateBanner({required this.updateProvider});

  final UpdateProvider updateProvider;

  @override
  Widget build(BuildContext context) {
    final info = updateProvider.availableUpdate;
    final show = updateProvider.showTopBanner && info != null;
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final viewBg = dark ? const Color(0xFFF4F6FA) : const Color(0xFF14171F);
    final viewFg = dark ? const Color(0xFF090C11) : Colors.white;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: GlassContainer(
                    borderRadius: AppRadius.sm,
                    blur: 10,
                    elevated: true,
                    borderColor: colors.border,
                    onTap: () => unawaited(
                      UpdateService.showUpdateAvailableDialog(context, info),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.system_update_rounded,
                          size: 18,
                          color: colors.textPrimary,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            'Update v${info.latestVersion} available',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        GestureDetector(
                          onTap: () => unawaited(
                            UpdateService.showUpdateAvailableDialog(
                              context,
                              info,
                            ),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: viewBg,
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                            ),
                            child: Text(
                              'View',
                              style: textTheme.labelSmall?.copyWith(
                                color: viewFg,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        InkWell(
                          onTap: updateProvider.dismissTopBanner,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: colors.textSecondary,
                            ),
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
