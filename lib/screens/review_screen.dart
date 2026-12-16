import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/scan_document.dart';
import '../providers/documents_provider.dart';
import '../providers/scan_session_provider.dart';
import '../providers/settings_provider.dart';
import '../scanner/scanner_engine.dart';
import '../theme/app_tokens.dart';
import '../widgets/scan_line_overlay.dart';
import 'camera_screen.dart';
import 'crop_screen.dart';

/// CamScanner-style Dark Studio Review & Edit Carousel for staged captures.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    this.initialIndex = 0,
  });

  final int initialIndex;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  static const Color _studioBg = Color(0xFF12151F);
  static const Color _barBg = Color(0xFF1A1E2C);
  static const Color _pillBg = Color(0xFF282D3E);

  late PageController _pageController;
  late int _currentIndex;

  bool _filterPanelOpen = false;
  bool _comparing = false;
  bool _compareLoading = false;
  bool _saving = false;

  final Map<String, String> _compareCache = {};
  final Set<String> _compareTempFiles = {};
  Timer? _sliderDebounce;

  @override
  void initState() {
    super.initState();
    final pageCount = context.read<ScanSessionProvider>().pages.length;
    final maxIdx = pageCount > 0 ? pageCount - 1 : 0;
    _currentIndex = widget.initialIndex.clamp(0, maxIdx);
    _pageController = PageController(
      viewportFraction: 0.84,
      initialPage: _currentIndex,
    );
  }

  @override
  void dispose() {
    _sliderDebounce?.cancel();
    _pageController.dispose();
    unawaited(_cleanupCompareFiles());
    super.dispose();
  }

  Future<void> _cleanupCompareFiles() async {
    final paths = _compareTempFiles.toList(growable: false);
    _compareTempFiles.clear();
    _compareCache.clear();
    for (final p in paths) {
      try {
        final f = File(p);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }

  String _compareKeyFor(StagedScanPage page) =>
      '${page.id}_${page.originalPath}_${page.rotation}_${page.quad.toJson().join(",")}';

  Future<void> _toggleCompare(StagedScanPage page) async {
    if (_comparing) {
      setState(() {
        _comparing = false;
        _compareLoading = false;
      });
      return;
    }

    final key = _compareKeyFor(page);
    if (_compareCache.containsKey(key)) {
      setState(() {
        _comparing = true;
        _compareLoading = false;
      });
      return;
    }

    setState(() {
      _comparing = true;
      _compareLoading = true;
    });

    try {
      final engine = context.read<ScannerEngine>();
      final session = context.read<ScanSessionProvider>();
      final tmpDir = await session.resolveTempDir();
      final outPath =
          '${tmpDir.path}${Platform.pathSeparator}compare_${page.id}_v${page.version}_r${page.rotation}.jpg';
      _compareTempFiles.add(outPath);

      await engine.process(
        page.originalPath,
        page.quad,
        page.rotation,
        FilterType.original,
        0.0,
        1.0,
        outPath,
        autoFlatten: page.autoFlatten,
      );

      if (!mounted) return;
      _compareCache[key] = outPath;
      setState(() => _compareLoading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _comparing = false;
        _compareLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load original comparison: $e')),
      );
    }
  }

  Future<void> _editTitle(ScanSessionProvider session) async {
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _ReviewTitleDialog(initialTitle: session.documentTitle),
    );
    if (updated != null && updated.trim().isNotEmpty && mounted) {
      session.setDocumentTitle(updated);
    }
  }

  Future<void> _deleteCurrentPage(
    ScanSessionProvider session,
    StagedScanPage page,
  ) async {
    final isLastPage = session.pages.length == 1;
    final colors = context.appColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isLastPage ? 'Discard Page?' : 'Delete Page?'),
        content: Text(
          isLastPage
              ? 'Remove this page and return to camera?'
              : 'Remove page ${_currentIndex + 1} from this scan?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isLastPage ? 'Discard' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    if (isLastPage) {
      session.removePage(page.id);
      Navigator.of(context).pop(null);
      return;
    }

    final removingIdx = _currentIndex;
    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    session.removePageAt(removingIdx);

    final nextLen = session.pages.length;
    final nextIdx = removingIdx >= nextLen ? nextLen - 1 : removingIdx;
    if (mounted) {
      setState(() => _currentIndex = nextIdx.clamp(0, nextLen - 1));
      if (_pageController.hasClients && nextLen > 0) {
        _pageController.jumpToPage(_currentIndex);
      }
    }
  }

  Future<void> _retakeCurrentPage(
    ScanSessionProvider session,
    StagedScanPage page,
  ) async {
    final idx = _currentIndex;
    final newPath = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => CameraScreen(
          retakeMode: true,
          retakePageNumber: idx + 1,
        ),
      ),
    );
    if (newPath == null || !mounted) return;

    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    final engine = context.read<ScannerEngine>();
    final settings = _maybeSettings(context);
    unawaited(
      session.retakePageAt(
        index: idx,
        newOriginalPath: newPath,
        engine: engine,
        defaultFilter: page.filter,
        autoFlatten: settings?.autoFlatten ?? page.autoFlatten,
        autoRotate: settings?.autoRotate ?? true,
      ),
    );
  }

  SettingsProvider? _maybeSettings(BuildContext context) {
    try {
      return context.read<SettingsProvider>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _rotateLeft(ScanSessionProvider session, StagedScanPage page) {
    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    final engine = context.read<ScannerEngine>();
    unawaited(
      session.reprocessPage(
        pageId: page.id,
        engine: engine,
        rotation: (page.rotation + 3) % 4,
      ),
    );
  }

  Future<void> _openCrop(
    ScanSessionProvider session,
    StagedScanPage page,
  ) async {
    final result = await Navigator.of(context).push<CropResult>(
      MaterialPageRoute<CropResult>(
        builder: (_) => CropScreen(
          imagePath: page.originalPath,
          initialQuad: page.quad,
          initialRotation: page.rotation,
          editMode: true,
        ),
      ),
    );
    if (result == null || !mounted) return;

    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    final engine = context.read<ScannerEngine>();
    unawaited(
      session.reprocessPage(
        pageId: page.id,
        engine: engine,
        quad: result.sourceQuad,
        rotation: result.rotation,
      ),
    );
  }

  void _selectFilter(
    ScanSessionProvider session,
    StagedScanPage page,
    FilterType nextFilter,
  ) {
    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    final engine = context.read<ScannerEngine>();
    unawaited(
      session.reprocessPage(
        pageId: page.id,
        engine: engine,
        filter: nextFilter,
      ),
    );
  }

  void _updateToneSlider(
    ScanSessionProvider session,
    StagedScanPage page, {
    double? brightness,
    double? contrast,
    bool immediate = false,
  }) {
    setState(() {
      _comparing = false;
      _compareLoading = false;
    });
    session.updatePage(
      page.id,
      (p) => p.copyWith(brightness: brightness, contrast: contrast),
    );
    _sliderDebounce?.cancel();
    final delay =
        immediate ? Duration.zero : const Duration(milliseconds: 140);
    _sliderDebounce = Timer(delay, () {
      if (!mounted) return;
      final latest = session.findPageById(page.id);
      if (latest == null) return;
      final engine = context.read<ScannerEngine>();
      unawaited(
        session.reprocessPage(
          pageId: latest.id,
          engine: engine,
          brightness: latest.brightness,
          contrast: latest.contrast,
        ),
      );
    });
  }

  void _applyFilterToAll(ScanSessionProvider session, StagedScanPage page) {
    final engine = context.read<ScannerEngine>();
    unawaited(
      session.applyFilterToAll(
        engine: engine,
        filter: page.filter,
        brightness: page.brightness,
        contrast: page.contrast,
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Applied filter to all ${session.pages.length} pages'),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }

  Future<void> _saveDocument(ScanSessionProvider session) async {
    if (_saving || session.pages.isEmpty) return;
    setState(() => _saving = true);

    try {
      final saved =
          await context.read<DocumentsProvider>().saveSession(session);
      if (!mounted) return;
      Navigator.of(context).pop<ScanDocument>(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save document: $e')),
      );
    }
  }

  void _goToPage(int index, int total) {
    if (index < 0 || index >= total || !_pageController.hasClients) return;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final session = context.watch<ScanSessionProvider>();
    final pages = session.pages;

    if (pages.isEmpty) {
      return const Scaffold(
        backgroundColor: _studioBg,
        body: SizedBox.shrink(),
      );
    }

    if (_currentIndex >= pages.length) {
      _currentIndex = pages.length - 1;
    }
    final activePage = pages[_currentIndex];

    return Scaffold(
      backgroundColor: _studioBg,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(session),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: pages.length,
                onPageChanged: (index) {
                  setState(() {
                    _currentIndex = index;
                    _comparing = false;
                    _compareLoading = false;
                  });
                },
                itemBuilder: (context, index) {
                  final page = pages[index];
                  final isActive = index == _currentIndex;
                  return _buildPageCard(
                    context,
                    session: session,
                    page: page,
                    isActive: isActive,
                    accentColor: colors.primary,
                  );
                },
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            _buildPagerRow(pages.length),
            const SizedBox(height: AppSpacing.sm),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: _filterPanelOpen
                  ? _buildFilterPanel(session, activePage, colors.primary)
                  : const SizedBox.shrink(),
            ),
            _buildBottomBar(session, activePage, colors.primary),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(ScanSessionProvider session) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back to camera',
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: InkWell(
              onTap: () => unawaited(_editTitle(session)),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 6,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: IntrinsicWidth(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          session.documentTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        CustomPaint(
                          size: const Size(double.infinity, 1.5),
                          painter: _DashedLinePainter(
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPageCard(
    BuildContext context, {
    required ScanSessionProvider session,
    required StagedScanPage page,
    required bool isActive,
    required Color accentColor,
  }) {
    final compareKey = _compareKeyFor(page);
    final comparePath =
        (isActive && _comparing && !_compareLoading) ? _compareCache[compareKey] : null;
    final imagePath = comparePath ?? page.displayImagePath;
    final showOriginalBadge =
        isActive && _comparing && !_compareLoading && comparePath != null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 22, left: 6, right: 6, bottom: 4),
            child: Center(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: Container(
                      key: ValueKey('${page.id}_${page.version}_${comparePath ?? "proc"}'),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 16,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: _PagePreviewImage(imagePath: imagePath),
                      ),
                    ),
                  ),
                  if (page.isProcessing)
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: ScanLineOverlay(
                          label: 'Processing...',
                          accentColor: accentColor,
                        ),
                      ),
                    ),
                  if (showOriginalBadge)
                    Positioned(
                      bottom: 12,
                      child: Container(
                        key: const ValueKey('compare_original_badge'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Text(
                          'Original',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (isActive) ...[
            Positioned(
              top: 6,
              left: 0,
              child: Tooltip(
                message: 'Delete page',
                child: Material(
                  color: _pillBg,
                  shape: const CircleBorder(
                    side: BorderSide(color: Colors.white24),
                  ),
                  elevation: 3,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => unawaited(_deleteCurrentPage(session, page)),
                    child: const SizedBox(
                      width: 34,
                      height: 34,
                      child: Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 2,
              child: Material(
                color: _comparing ? accentColor : _pillBg,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                elevation: 2,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  onTap: page.isProcessing
                      ? null
                      : () => unawaited(_toggleCompare(page)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_compareLoading)
                          const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        else
                          const Icon(
                            Icons.compare_rounded,
                            color: Colors.white,
                            size: 15,
                          ),
                        const SizedBox(width: 5),
                        const Text(
                          'Compare',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPagerRow(int total) {
    final canPrev = _currentIndex > 0;
    final canNext = _currentIndex < total - 1;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _PagerArrowButton(
          icon: Icons.chevron_left_rounded,
          enabled: canPrev,
          tooltip: 'Previous page',
          onTap: () => _goToPage(_currentIndex - 1, total),
        ),
        const SizedBox(width: 14),
        Text(
          '${_currentIndex + 1}/$total',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 14),
        _PagerArrowButton(
          icon: Icons.chevron_right_rounded,
          enabled: canNext,
          tooltip: 'Next page',
          onTap: () => _goToPage(_currentIndex + 1, total),
        ),
      ],
    );
  }

  Widget _buildFilterPanel(
    ScanSessionProvider session,
    StagedScanPage page,
    Color accentColor,
  ) {
    final hasToneChange = page.brightness != 0.0 || page.contrast != 1.0;
    return Container(
      decoration: const BoxDecoration(
        color: _barBg,
        border: Border(top: BorderSide(color: Colors.white12)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                'Filters',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (hasToneChange)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: () => _updateToneSlider(
                    session,
                    page,
                    brightness: 0.0,
                    contrast: 1.0,
                    immediate: true,
                  ),
                  child: const Text('Reset', style: TextStyle(fontSize: 12)),
                ),
              if (session.pages.length > 1)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: accentColor,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: () => _applyFilterToAll(session, page),
                  icon: const Icon(Icons.done_all_rounded, size: 15),
                  label: const Text(
                    'Apply to all',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: FilterType.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) {
                final item = FilterType.values[index];
                final selected = item == page.filter;
                return ChoiceChip(
                  label: Text(
                    item.label,
                    style: TextStyle(
                      color: selected ? Colors.white : Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  selected: selected,
                  showCheckmark: false,
                  backgroundColor: _pillBg,
                  selectedColor: accentColor,
                  side: BorderSide(
                    color: selected ? accentColor : Colors.white24,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onSelected: (_) => _selectFilter(session, page, item),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const SizedBox(
                width: 56,
                child: Text(
                  'Bright',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    activeTrackColor: accentColor,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: page.brightness,
                    min: -0.5,
                    max: 0.5,
                    onChanged: (v) =>
                        _updateToneSlider(session, page, brightness: v),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const SizedBox(
                width: 56,
                child: Text(
                  'Contrast',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    activeTrackColor: accentColor,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: page.contrast,
                    min: 0.6,
                    max: 1.8,
                    onChanged: (v) =>
                        _updateToneSlider(session, page, contrast: v),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(
    ScanSessionProvider session,
    StagedScanPage page,
    Color accentColor,
  ) {
    return Container(
      color: _barBg,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: _ReviewBarAction(
              icon: Icons.camera_alt_outlined,
              label: 'Retake',
              onTap: _saving
                  ? null
                  : () => unawaited(_retakeCurrentPage(session, page)),
            ),
          ),
          Expanded(
            child: _ReviewBarAction(
              icon: Icons.rotate_90_degrees_ccw_rounded,
              label: 'Left',
              onTap: _saving ? null : () => _rotateLeft(session, page),
            ),
          ),
          Expanded(
            child: _ReviewBarAction(
              icon: Icons.auto_fix_high_rounded,
              label: 'Filter',
              active: _filterPanelOpen,
              activeColor: accentColor,
              onTap: _saving
                  ? null
                  : () => setState(() => _filterPanelOpen = !_filterPanelOpen),
            ),
          ),
          Expanded(
            child: _ReviewBarAction(
              icon: Icons.crop_rounded,
              label: 'Crop',
              onTap:
                  _saving ? null : () => unawaited(_openCrop(session, page)),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Semantics(
            button: true,
            label: 'Save document',
            child: Material(
              color: accentColor,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: _saving ? null : () => unawaited(_saveDocument(session)),
                child: SizedBox(
                  width: 64,
                  height: 42,
                  child: Center(
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.check_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PagePreviewImage extends StatelessWidget {
  const _PagePreviewImage({required this.imagePath});

  final String imagePath;

  @override
  Widget build(BuildContext context) {
    return Image.file(
      File(imagePath),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => Container(
        width: 240,
        height: 320,
        color: const Color(0xFF1F2435),
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, color: Colors.white54, size: 42),
            SizedBox(height: 8),
            Text(
              'Preview unavailable',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _PagerArrowButton extends StatelessWidget {
  const _PagerArrowButton({
    required this.icon,
    required this.enabled,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: enabled ? const Color(0xFF3A4054) : const Color(0xFF222635),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: enabled ? onTap : null,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(
              icon,
              size: 20,
              color: enabled ? Colors.white : Colors.white30,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewBarAction extends StatelessWidget {
  const _ReviewBarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.activeColor = const Color(0xFF2F5BFF),
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final tint = active ? activeColor : Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: tint, size: 22),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: active ? activeColor : Colors.white70,
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    const dashWidth = 4.0;
    const gap = 3.0;
    double x = 0;
    final y = size.height * 0.5;
    while (x < size.width) {
      final end = (x + dashWidth).clamp(0.0, size.width);
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dashWidth + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ReviewTitleDialog extends StatefulWidget {
  const _ReviewTitleDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_ReviewTitleDialog> createState() => _ReviewTitleDialogState();
}

class _ReviewTitleDialogState extends State<_ReviewTitleDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename Document'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.of(context).pop(v),
        decoration: const InputDecoration(hintText: 'Document name'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
