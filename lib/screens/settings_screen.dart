import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/filter_type.dart';
import '../models/pdf_options.dart';
import '../providers/settings_provider.dart';
import '../providers/update_provider.dart';
import '../services/update_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import '../widgets/import_options_sheet.dart';

/// App preferences and offline open-source credits screen.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final settings = context.watch<SettingsProvider>();
    final updateProvider = context.watch<UpdateProvider>();

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.maxContentWidth,
              ),
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                children: [
                  Row(
                    children: [
                      GlassCircleButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Text(
                        'Settings',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  _SectionLabel('Appearance'),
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
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            for (final mode in ThemeMode.values)
                              GlassPillButton(
                                label: switch (mode) {
                                  ThemeMode.system => 'System',
                                  ThemeMode.light => 'Light',
                                  ThemeMode.dark => 'Dark',
                                },
                                selected: settings.themeMode == mode,
                                onTap: () => unawaited(
                                  settings.setThemeMode(mode),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _SectionLabel('Scanner'),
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
                            'Auto-capture when steady',
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            'Automatically snaps photo once corners stay still.',
                            style: textTheme.bodySmall,
                          ),
                          value: settings.autoCapture,
                          onChanged: (v) =>
                              unawaited(settings.setAutoCapture(v)),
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
                                onTap: () => unawaited(
                                  settings.setDefaultFilter(filter),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _SectionLabel('PDF Export Defaults'),
                  const SizedBox(height: AppSpacing.sm),
                  GlassContainer(
                    elevated: true,
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Page Size',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            for (final size in PdfPageSize.values)
                              GlassPillButton(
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
                          'Quality',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            for (final q in PdfQuality.values)
                              GlassPillButton(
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
                  _SectionLabel('CamScanner Migration'),
                  const SizedBox(height: AppSpacing.sm),
                  GlassContainer(
                    elevated: true,
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Import PDFs & Images',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Select multiple PDFs or exported photos from CamScanner to restore them into Recent with original names and dates.',
                          style: textTheme.bodySmall,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                unawaited(runBulkImportWithProgress(context)),
                            icon: const Icon(Icons.folder_copy_rounded, size: 18),
                            label: const Text('Import PDFs / Images'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _SectionLabel('About'),
                  const SizedBox(height: AppSpacing.sm),
                  GlassContainer(
                    elevated: true,
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const AppLogoMark(size: 46),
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
                        const SizedBox(height: AppSpacing.md),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.system_update_rounded,
                            color: colors.primary,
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
                                    color: colors.primarySoft,
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.pill,
                                    ),
                                  ),
                                  child: Text(
                                    'New',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colors.primary,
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
                            color: colors.primary,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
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
