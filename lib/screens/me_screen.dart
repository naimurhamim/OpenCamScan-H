import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/filter_type.dart';
import '../models/pdf_options.dart';
import '../providers/documents_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/update_provider.dart';
import '../services/update_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/doc_actions.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';
import '../widgets/simple_button_group.dart';

/// CamScanner-style Me tab housing local storage profile, Google Drive placeholder,
/// scan/PDF preferences, migration, and GitHub version update checks.
class MeScreen extends StatelessWidget {
  const MeScreen({super.key, this.showBackButton = false});

  final bool showBackButton;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final contrastBg = dark ? const Color(0xFFF4F6FA) : const Color(0xFF14171F);
    final contrastFg = dark ? const Color(0xFF090C11) : Colors.white;
    final neutralBoxFill =
        dark ? const Color(0xFF141820) : const Color(0xFFF5F7FA);
    final textTheme = Theme.of(context).textTheme;
    final settings = context.watch<SettingsProvider>();
    final docsProvider = context.watch<DocumentsProvider>();
    final updateProvider = context.watch<UpdateProvider>();

    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        showBackButton ? AppSpacing.xl : AppLayout.navClearance,
      ),
      children: [
        Row(
          children: [
            if (showBackButton) ...[
              GlassCircleButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                size: 40,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: AppSpacing.md),
            ],
            Text(
              'Me',
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              Row(
                children: [
                  const AppLogoMark(size: 52),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OpenCamScan-H',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${docsProvider.documents.length} documents • ${docsProvider.folders.length} folders',
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: AppSpacing.xl),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.cloud_outlined, color: colors.textPrimary),
                title: const Text('Google Drive Backup'),
                subtitle: Text(
                  'Per-account Gmail Drive storage',
                  style: textTheme.bodySmall,
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: neutralBoxFill,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    'Coming Soon',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Google Drive backup will be added in a future update.',
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: AppSpacing.md),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: colors.textPrimary,
                ),
                title: const Text('Trash'),
                subtitle: Text(
                  '${docsProvider.trashedCount} deleted • Auto-deletes after 30 days',
                  style: textTheme.bodySmall,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (docsProvider.trashedCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: dark
                              ? const Color(0xFF1C222E)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          border: Border.all(color: colors.border),
                        ),
                        child: Text(
                          '${docsProvider.trashedCount}',
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
                onTap: () => unawaited(openTrashScreen(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _SectionLabel('Scan & PDF Settings'),
        const SizedBox(height: AppSpacing.sm),
        GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Shutter sound',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Play camera shutter click and haptic when snapping.',
                  style: textTheme.bodySmall,
                ),
                value: settings.shutterSound,
                onChanged: (v) => unawaited(settings.setShutterSound(v)),
              ),
              const Divider(height: AppSpacing.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Anti-shake capture',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Wait briefly for phone steadiness before snapping.',
                  style: textTheme.bodySmall,
                ),
                value: settings.antiShake,
                onChanged: (v) => unawaited(settings.setAntiShake(v)),
              ),
              const Divider(height: AppSpacing.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Live auto-detect & capture',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Off by default — capture first, then edit edges like CamScanner.',
                  style: textTheme.bodySmall,
                ),
                value: settings.autoCapture,
                onChanged: (v) => unawaited(settings.setAutoCapture(v)),
              ),
              const Divider(height: AppSpacing.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Auto-flatten curved pages',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Automatically straighten bent books and folded sheets.',
                  style: textTheme.bodySmall,
                ),
                value: settings.autoFlatten,
                onChanged: (v) => unawaited(settings.setAutoFlatten(v)),
              ),
              const Divider(height: AppSpacing.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Auto-orient pages',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Automatically rotate sideways or upside-down scans upright.',
                  style: textTheme.bodySmall,
                ),
                value: settings.autoRotate,
                onChanged: (v) => unawaited(settings.setAutoRotate(v)),
              ),
              const Divider(height: AppSpacing.xl),
              Text(
                'Default Filter',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final filter in FilterType.values)
                    GlassPillButton(
                      label: filter.label,
                      selected: settings.defaultFilter == filter,
                      onTap: () => unawaited(settings.setDefaultFilter(filter)),
                    ),
                ],
              ),
              const Divider(height: AppSpacing.xl),
              Text(
                'PDF Page Size',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SimpleButtonGroup(
                contrastActive: true,
                items: [
                  for (final size in PdfPageSize.values)
                    SimpleButtonItem(
                      label: size.label,
                      selected: settings.defaultPdfPageSize == size,
                      onTap: () => unawaited(
                        settings.setDefaultPdfPageSize(size),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'PDF Quality',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SimpleButtonGroup(
                contrastActive: true,
                items: [
                  for (final q in PdfQuality.values)
                    SimpleButtonItem(
                      label: q.label,
                      selected: settings.defaultPdfQuality == q,
                      onTap: () => unawaited(
                        settings.setDefaultPdfQuality(q),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _SectionLabel('Appearance & Import'),
        const SizedBox(height: AppSpacing.sm),
        GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Theme',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SimpleButtonGroup(
                contrastActive: true,
                items: [
                  for (final mode in ThemeMode.values)
                    SimpleButtonItem(
                      label: switch (mode) {
                        ThemeMode.system => 'System',
                        ThemeMode.light => 'Light',
                        ThemeMode.dark => 'Dark',
                      },
                      selected: settings.themeMode == mode,
                      onTap: () => unawaited(settings.setThemeMode(mode)),
                    ),
                ],
              ),
              const Divider(height: AppSpacing.xl),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.folder_copy_rounded,
                  color: colors.textPrimary,
                ),
                title: const Text('CamScanner Migration'),
                subtitle: Text(
                  'Import PDFs & images preserving titles and dates',
                  style: textTheme.bodySmall,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(runBulkImportWithProgress(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _SectionLabel('About & Updates'),
        const SizedBox(height: AppSpacing.sm),
        GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const AppLogoMark(size: 40),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OpenCamScan-H',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Version ${updateProvider.currentVersion} • MIT License',
                          style: textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                '100% offline scanning and storage with zero ads or trackers. Internet is used only to check GitHub Releases for app updates. Powered by OpenCV (Apache-2.0) and Manrope (OFL 1.1).',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.system_update_rounded,
                  color: colors.textPrimary,
                ),
                title: const Text('Check for Updates'),
                subtitle: Text(
                  updateProvider.hasUpdate
                      ? 'New version v${updateProvider.availableUpdate!.latestVersion} available'
                      : 'Check latest release on GitHub',
                  style: textTheme.bodySmall,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (updateProvider.hasUpdate)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: contrastBg,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Text(
                          'New',
                          style: textTheme.labelSmall?.copyWith(
                            color: contrastFg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
                onTap: () {
                  final available = updateProvider.availableUpdate;
                  if (available != null) {
                    unawaited(
                      UpdateService.showUpdateAvailableDialog(
                        context,
                        available,
                      ),
                    );
                    return;
                  }
                  unawaited(
                    UpdateService.checkForUpdate(
                      context,
                      onUpdateFound: updateProvider.recordFoundUpdate,
                      onUpToDate: updateProvider.markUpToDate,
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.article_outlined,
                  color: colors.textPrimary,
                ),
                title: const Text('Open-source licenses'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'OpenCamScan-H',
                  applicationVersion: updateProvider.currentVersion,
                  applicationIcon: const Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.sm),
                    child: AppLogoMark(size: 56),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const _SectionLabel('Support & Community'),
        const SizedBox(height: AppSpacing.sm),
        GlassContainer(
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          onTap: () => unawaited(_openGitHubRepo()),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: neutralBoxFill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.border),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.star_rounded,
                  color: colors.textPrimary,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Star OpenCamScan-H on GitHub',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Enjoying this free, ad-free scanner? Support us by giving a Star on GitHub.',
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'github.com/naimurhamim/OpenCamScan-H',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: contrastBg,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.star_rounded,
                      size: 14,
                      color: contrastFg,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Star',
                      style: textTheme.labelSmall?.copyWith(
                        color: contrastFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openGitHubRepo() async {
    final uri = Uri.tryParse(UpdateService.repoUrl);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.xs),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: context.appColors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
