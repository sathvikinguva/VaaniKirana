import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/app_config.dart';
import '../core/providers.dart';

class SupabaseService {
  static Future<void> initialize(AppConfig config) =>
      Supabase.initialize(url: config.supabaseUrl, publishableKey: config.supabaseAnonKey);
}

/// Emits whenever an order row visible to the signed-in user changes (Supabase Realtime,
/// filtered by RLS). Screens listen and refetch through the backend.
final orderUpdatesProvider = StreamProvider.autoDispose<int>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final controller = StreamController<int>();
  var count = 0;
  final channel = client
      .channel('orders-${DateTime.now().microsecondsSinceEpoch}')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'orders',
        callback: (_) => controller.add(++count),
      )
      .subscribe();
  ref.onDispose(() {
    client.removeChannel(channel);
    controller.close();
  });
  return controller.stream;
});
