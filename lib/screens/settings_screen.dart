import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../widgets/glass_surface.dart';
import 'me_screen.dart';

/// Standalone route wrapper around [MeScreen] for direct push navigation.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GlassBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.maxContentWidth,
              ),
              child: const MeScreen(showBackButton: true),
            ),
          ),
        ),
      ),
    );
  }
}
