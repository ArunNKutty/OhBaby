import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/app_database.dart';
import 'data/drift_repository.dart';
import 'data/feeding_store.dart';
import 'platform/browser.dart';
import 'screens/splash_screen.dart';
import 'sync/api_client.dart';
import 'sync/sync_service.dart';
import 'theme.dart';

Future<void> main() async {
  captureInvite();
  captureInterest();
  captureEmailAction();
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Google Sans'], await rootBundle.loadString('assets/fonts/GoogleSans-OFL.txt'));
    yield LicenseEntryWithLineBreaks(['Nunito'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final store = FeedingStore(storageReady: false);
  final api = ApiClient();
  final sync = SyncService(store);
  store
    ..api = api
    ..performSync = sync.syncNow;

  unawaited(
    store.attachPersistentStorage(() async {
      final db = AppDatabase();
      return DriftFeedingRepository(db);
    }),
  );

  runApp(BabyFeedTrackerApp(store: store, backgroundTasks: true));
}

// Built once: a new ThemeData each change reads as a new theme, and animates.
final _lightTheme = buildTheme(Brightness.light);
final _darkTheme = buildTheme(Brightness.dark);

class BabyFeedTrackerApp extends StatefulWidget {
  const BabyFeedTrackerApp({
    super.key,
    required this.store,
    this.backgroundTasks = false,
  });

  final FeedingStore store;
  final bool backgroundTasks;

  @override
  State<BabyFeedTrackerApp> createState() => _BabyFeedTrackerAppState();
}

class _BabyFeedTrackerAppState extends State<BabyFeedTrackerApp> with WidgetsBindingObserver {
  Timer? _syncTimer;
  Timer? _eventTimer;
  late final StreamSubscription<Uri> _hashes;
  late final StreamSubscription<void> _interest;
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    _hashes = hashChanges.listen(handleHashChange);
    _interest = interestSaved.listen((_) => _messenger.currentState?.showSnackBar(
          const SnackBar(content: Text('You’re on the list! We’ll email you when there’s news about the bedside button.')),
        ));
    if (!widget.backgroundTasks) return;
    WidgetsBinding.instance.addObserver(this);
    _syncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      widget.store.performSync?.call();
    });
    _eventTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      final api = widget.store.api;
      if (api == null) return;
      SyncService(widget.store).flushEvents();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      hideBootSplash();
      _onOpen();
    });
  }

  // The launch sync runs once the saved data is read: see attachPersistentStorage.
  void _onOpen() => widget.store.track('app_opened', {'display_mode': displayMode()});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      final api = widget.store.api;
      if (api != null) SyncService(widget.store).flushEvents();
    }
  }

  @override
  void dispose() {
    _hashes.cancel();
    _interest.cancel();
    _syncTimer?.cancel();
    _eventTimer?.cancel();
    if (widget.backgroundTasks) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, home) => MaterialApp(
        title: 'Oh baby baby!',
        scaffoldMessengerKey: _messenger,
        debugShowCheckedModeBanner: false,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: widget.store.themeMode,
        builder: (context, child) => ColoredBox(
          color: context.colors.bg,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
        home: home,
      ),
      child: SplashScreen(store: widget.store),
    );
  }
}
