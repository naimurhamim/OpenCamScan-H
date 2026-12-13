import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/documents_provider.dart';
import 'providers/scan_session_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/update_provider.dart';
import 'scanner/opencv_engine.dart';
import 'scanner/scanner_engine.dart';
import 'screens/main_shell.dart';
import 'screens/splash_screen.dart';
import 'services/storage_service.dart';
import 'theme/app_theme.dart';

/// Global route observer so camera resources release cleanly when overlays/editors push on top.
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

/// Root OpenCamScan-H application wiring providers, frosted glass themes, and splash gate.
class OpenCamScanApp extends StatelessWidget {
  const OpenCamScanApp({
    super.key,
    this.skipSplash = false,
    this.scannerEngine,
    this.storageService,
    this.updateProvider,
    this.autoCheckUpdates = true,
  });

  final bool skipSplash;
  final ScannerEngine? scannerEngine;
  final StorageService? storageService;
  final UpdateProvider? updateProvider;
  final bool autoCheckUpdates;

  @override
  Widget build(BuildContext context) {
    final engine = scannerEngine ?? OpenCvDartEngine();
    final storage = storageService ?? StorageService();

    return MultiProvider(
      providers: [
        Provider<ScannerEngine>(
          create: (_) => engine,
          dispose: (_, e) => e.dispose(),
        ),
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider()..load(),
        ),
        ChangeNotifierProvider<DocumentsProvider>(
          create: (_) => DocumentsProvider(
            storage: storage,
            engine: engine,
          )..load(),
        ),
        ChangeNotifierProvider<ScanSessionProvider>(
          create: (_) => ScanSessionProvider(),
        ),
        if (updateProvider != null)
          ChangeNotifierProvider<UpdateProvider>.value(value: updateProvider!)
        else
          ChangeNotifierProvider<UpdateProvider>(
            create: (_) => UpdateProvider(autoCheckOnStart: autoCheckUpdates),
          ),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          return MaterialApp(
            title: 'OpenCamScan-H',
            debugShowCheckedModeBanner: false,
            themeMode: settings.themeMode,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            navigatorObservers: [appRouteObserver],
            home: _EntryGate(skipSplash: skipSplash),
          );
        },
      ),
    );
  }
}

class _EntryGate extends StatefulWidget {
  const _EntryGate({required this.skipSplash});

  final bool skipSplash;

  @override
  State<_EntryGate> createState() => _EntryGateState();
}

class _EntryGateState extends State<_EntryGate> {
  late bool _showingSplash;

  @override
  void initState() {
    super.initState();
    _showingSplash = !widget.skipSplash;
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final child = _showingSplash
        ? SplashScreen(
            key: const ValueKey('splash'),
            onFinished: () {
              if (mounted) setState(() => _showingSplash = false);
            },
          )
        : const MainShell(key: ValueKey('main_shell'));

    return AnimatedSwitcher(
      duration:
          disableAnim ? Duration.zero : const Duration(milliseconds: 300),
      child: child,
    );
  }
}
