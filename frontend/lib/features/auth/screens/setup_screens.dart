import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/auth_controller.dart';

/// Shown when Supabase is not configured. The app never fakes authentication.
class ConfigMissingScreen extends StatelessWidget {
  const ConfigMissingScreen({super.key, required this.missing});

  final List<String> missing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: ResponsiveBody(
        maxWidth: 640,
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Icon(Icons.settings_suggest, size: 56, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text('Vaani Kirana needs configuration', style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          const Text(
            'Sign-in, stores and orders use a hosted Supabase project. '
            'It is not configured yet, so the app cannot sign you in or place real orders. '
            'Nothing is simulated.',
          ),
          const SizedBox(height: 16),
          Text('Missing settings:', style: theme.textTheme.titleMedium),
          for (final m in missing) ListTile(dense: true, leading: const Icon(Icons.close, color: Colors.red), title: Text(m)),
          const SizedBox(height: 8),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '1. Create a Supabase project and run the SQL files in supabase/migrations.\n'
                '2. Copy .env.example to .env and fill SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY.\n'
                '3. Restart with: docker compose up --build\n\n'
                'See README.md for details.',
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class ProfileErrorScreen extends ConsumerWidget {
  const ProfileErrorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text(session.error ?? 'Could not load your profile.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => ref.read(authControllerProvider.notifier).retryProfile(), child: const Text('Retry')),
            TextButton(onPressed: () => ref.read(authControllerProvider.notifier).signOut(), child: const Text('Sign out')),
          ]),
        ),
      ),
    );
  }
}
