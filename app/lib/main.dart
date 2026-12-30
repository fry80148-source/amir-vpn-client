import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';
import 'core/android_core.dart';
import 'core/core_api.dart';
import 'core/core_controller.dart';
import 'core/core_process.dart';
import 'core/ports.dart';
import 'core/tun_service.dart';
import 'core/updates.dart';
import 'desktop/desktop_integration.dart';
import 'ui/app.dart';
// مسیر فایل LicenseGateScreen را با محل واقعی آن در پروژه هماهنگ کن:
import 'ui/license_gate_screen.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) return runAndroid();

  final dataDir = CoreLocator.dataDir(args);
  final settings = await AppSettings.load(dataDir);
  final process = CoreProcess(
    executable: CoreProcess.executableFrom(args),
    dataDir: dataDir,
  );
  final core = CoreController(
    process.connect,
    moveStoppedCore: (port) async {
      final listen = await CoreLocator.dashboardListen(dataDir);
      await CoreLocator.setDashboardListen(dataDir, withPort(listen, port));
      process.retryNow();
    },
    retryStoppedCore: () async => process.retryNow(),
    tunService: Platform.isWindows || Platform.isLinux || Platform.isMacOS
        ? TunService.besideCore(process.executable)
        : null,
  )..start();

  AppLifecycleListener(
    onResume: core.retryNow,
    onShow: () => core.onScreen = true,
    onHide: () => core.onScreen = false,
  );

  final navigatorKey = GlobalKey<NavigatorState>();
  Updates.start(core, settings, args: args);

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    DesktopIntegration(
      core: core,
      settings: settings,
      process: process,
      navigatorKey: navigatorKey,
      startHidden:
          (args.contains('--autostart') || args.contains('--hidden')) &&
          !args.contains('--show'),
      autostarted: args.contains('--autostart'),
      manageAutostart: !args.any((a) => a.startsWith('--data-dir=')),
    ).start();
  }

  // اجرای اپ پس از عبور از بررسی لایسنس
  _launchWithLicenseGate(
    () => VpnApp(core: core, settings: settings, navigatorKey: navigatorKey),
  );
}

Future<void> runAndroid() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidCore.listenForHomeRequests();

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  final dataDir = await AndroidCore.dataDir();
  final settings = await AppSettings.load(dataDir);
  await AndroidCore.loadMode();
  await AndroidCore.prepareFirstRunRouting(
    settings,
    systemCountry:
        WidgetsBinding.instance.platformDispatcher.locale.countryCode,
  );

  final core = CoreController(
    AndroidCore(dataDir).connect,
    turnOn: AndroidCore.setOn,
  )..start();

  AppLifecycleListener(
    onResume: core.retryNow,
    onShow: () => core.onScreen = true,
    onHide: () => core.onScreen = false,
  );

  Updates.start(core, settings);

  // اجرای اپ اندروید پس از عبور از بررسی لایسنس
  _launchWithLicenseGate(
    () => VpnApp(core: core, settings: settings),
  );
}

void _launchWithLicenseGate(Widget Function() buildMainApp) {
  runApp(
    _LicenseBootstrapper(buildMainApp: buildMainApp),
  );
}

class _LicenseBootstrapper extends StatefulWidget {
  const _LicenseBootstrapper({required this.buildMainApp});

  final Widget Function() buildMainApp;

  @override
  State<_LicenseBootstrapper> createState() => _LicenseBootstrapperState();
}

class _LicenseBootstrapperState extends State<_LicenseBootstrapper> {
  bool _unlocked = false;

  @override
  Widget build(BuildContext context) {
    if (_unlocked) {
      return widget.buildMainApp();
    }

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'AmirVP',
      home: LicenseGateScreen(
        onUnlocked: () {
          if (mounted) {
            setState(() => _unlocked = true);
          }
        },
      ),
    );
  }
}
