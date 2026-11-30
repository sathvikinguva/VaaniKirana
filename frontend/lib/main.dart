import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/providers.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/screens/setup_screens.dart';
import 'services/supabase_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = await AppConfig.load();
  if (!config.isSupabaseConfigured) {
    // No fake auth: explain what is missing instead.
    runApp(MaterialApp(
      title: 'Vaani Kirana',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: ConfigMissingScreen(missing: config.missing),
    ));
    return;
  }
  await SupabaseService.initialize(config);
  runApp(ProviderScope(
    retry: (_, _) => null, // surface errors immediately; screens offer explicit retry
    overrides: [appConfigProvider.overrideWithValue(config)],
    child: const VaaniKiranaApp(),
  ));
}

class VaaniKiranaApp extends ConsumerWidget {
  const VaaniKiranaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Vaani Kirana',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
