import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/app_config.dart';
import 'core/app_theme.dart';
import 'data/ledger_repository.dart';
import 'data/models/ledger_models.dart';
import 'ui/home/home_shell.dart';
import 'ui/login/login_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  LedgerRepository? supabaseRepo;
  if (AppConfig.hasSupabaseConfig) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabasePublishableKey,
    );
    supabaseRepo = SupabaseLedgerRepository(Supabase.instance.client);
  }

  runApp(
    BeautyLedgerApp(
      hasSupabaseConfig: AppConfig.hasSupabaseConfig,
      supabaseRepository: supabaseRepo,
    ),
  );
}

class BeautyLedgerApp extends StatefulWidget {
  const BeautyLedgerApp({
    super.key,
    required this.hasSupabaseConfig,
    this.supabaseRepository,
    this.demoRepositoryFactory,
  });

  final bool hasSupabaseConfig;
  final LedgerRepository? supabaseRepository;
  final LedgerRepository Function()? demoRepositoryFactory;

  @override
  State<BeautyLedgerApp> createState() => _BeautyLedgerAppState();
}

class _BeautyLedgerAppState extends State<BeautyLedgerApp> {
  LedgerRepository? _activeRepo;
  StaffSession? _session;
  String? _bannerMessage;

  @override
  void initState() {
    super.initState();
    final existingSession = widget.supabaseRepository?.currentSession;
    if (existingSession != null) {
      _activeRepo = widget.supabaseRepository;
      _session = existingSession;
    }
  }

  Future<void> _enterDemoMode() async {
    final demoRepo = widget.demoRepositoryFactory?.call() ??
        InMemoryLedgerRepository(seedDemoData: true);
    final session = await demoRepo.signIn(
      email: 'demo@shop.local',
      password: 'demo-password',
    );
    if (!mounted) return;
    setState(() {
      _activeRepo = demoRepo;
      _session = session;
      _bannerMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: (_activeRepo != null && _session != null)
          ? HomeShell(
              repository: _activeRepo!,
              session: _session!,
              onSignedOut: (reason) {
                setState(() {
                  _activeRepo = null;
                  _session = null;
                  _bannerMessage = reason;
                });
              },
            )
          : LoginPage(
              hasSupabaseConfig: widget.hasSupabaseConfig,
              supabaseRepository: widget.supabaseRepository,
              bannerMessage: _bannerMessage,
              onLoginSuccess: (repo, session) {
                setState(() {
                  _activeRepo = repo;
                  _session = session;
                  _bannerMessage = null;
                });
              },
              onEnterDemoMode: _enterDemoMode,
            ),
    );
  }
}
