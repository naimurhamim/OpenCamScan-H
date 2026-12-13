import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';

/// Documents library home screen (populated with full scan workflows in M5).
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    const AppLogoMark(size: 44),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OpenCamScan',
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          Text(
                            '100% Offline • Open Source',
                            style: textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    GlassCircleButton(
                      icon: Icons.tune_rounded,
                      tooltip: 'Settings',
                      onTap: () {},
                    ),
                  ],
                ),
                const Spacer(),
                GlassContainer(
                  elevated: true,
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.document_scanner_rounded,
                        size: 52,
                        color: colors.primary,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'No documents yet',
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Scan papers, receipts, or notes with automatic edge detection.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodySmall,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      NavyPillButton(
                        label: 'Scan Document',
                        icon: Icons.camera_alt_rounded,
                        onPressed: () {},
                      ),
                    ],
                  ),
                ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
