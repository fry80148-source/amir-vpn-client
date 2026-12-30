import 'dart:io';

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

// کلید نمونه برای تست؛ در نسخه نهایی با سیستم لایسنس خودت جایگزین کن
const String _expectedLicenseKey = 'AMIRVP-PRO';

/// The desktop app starts the core as its child process (`-app`) and stops
/// it on quit. Arguments: `--data-dir=<path>` (default: see
/// [CoreLocator.dataDir]) and `--core=<path>` (default:
/// [CoreProcess.executableFrom], `core\arman-vpn-core.exe` beside the app).
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) return runAndroid();

  final dataDir = CoreLocator.dataDir(args);
  final settings = await AppSettings.load(dataDir);
  final licenseStore = _LicenseStore(File('$dataDir${Platform.pathSeparator}license.key'));
  final hasLicense = await licenseStore.isValid();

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

  runApp(
    _LicenseShell(
      initiallyUnlocked: hasLicense,
      licenseStore: licenseStore,
      child: VpnApp(core: core, settings: settings, navigatorKey: navigatorKey),
    ),
  );
}

/// Android: the core runs in this app's process, in a foreground service
/// that keeps the proxy up while the UI is closed.
Future<void> runAndroid() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidCore.listenForHomeRequests();

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      systemNavigationBarColor: Color(0x00000000),
    ),
  );

  final dataDir = await AndroidCore.dataDir();
  final settings = await AppSettings.load(dataDir);
  final licenseStore = _LicenseStore(File('$dataDir${Platform.pathSeparator}license.key'));
  final hasLicense = await licenseStore.isValid();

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

  runApp(
    _LicenseShell(
      initiallyUnlocked: hasLicense,
      licenseStore: licenseStore,
      child: VpnApp(core: core, settings: settings),
    ),
  );
}

class _LicenseStore {
  const _LicenseStore(this.file);

  final File file;

  Future<bool> isValid() async {
    try {
      if (!await file.exists()) return false;
      final saved = (await file.readAsString()).trim();
      return saved == _expectedLicenseKey;
    } catch (_) {
      return false;
    }
  }

  Future<bool> activate(String key) async {
    final normalized = key.trim();
    if (normalized != _expectedLicenseKey) return false;
    await file.parent.create(recursive: true);
    await file.writeAsString(normalized);
    return true;
  }
}

class _LicenseShell extends StatefulWidget {
  const _LicenseShell({
    required this.initiallyUnlocked,
    required this.licenseStore,
    required this.child,
  });

  final bool initiallyUnlocked;
  final _LicenseStore licenseStore;
  final Widget child;

  @override
  State<_LicenseShell> createState() => _LicenseShellState();
}

class _LicenseShellState extends State<_LicenseShell> {
  late bool _unlocked = widget.initiallyUnlocked;
  final TextEditingController _controller = TextEditingController();
  String? _errorText;
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submitLicense() async {
    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final ok = await widget.licenseStore.activate(_controller.text);
    if (!mounted) return;

    if (ok) {
      setState(() {
        _submitting = false;
        _unlocked = true;
      });
    } else {
      setState(() {
        _submitting = false;
        _errorText = 'کلید لایسنس معتبر نیست.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked) return widget.child;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'AmirVP',
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'AmirVP License',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _controller,
                    decoration: InputDecoration(
                      labelText: 'License Key',
                      errorText: _errorText,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _submitting ? null : _submitLicense,
                    child: Text(_submitting ? 'Checking...' : 'Activate'),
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
