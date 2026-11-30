import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../repositories/auth_repository.dart';
import '../repositories/catalog_repository.dart';
import '../repositories/order_repository.dart';
import '../repositories/store_repository.dart';
import '../services/api_service.dart';
import '../services/voice_service.dart';
import 'config/app_config.dart';

/// Overridden in main() after configuration is loaded.
final appConfigProvider = Provider<AppConfig>((ref) => throw UnimplementedError('AppConfig not loaded'));

final supabaseClientProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);

final apiServiceProvider = Provider<ApiService>((ref) {
  final config = ref.watch(appConfigProvider);
  final client = ref.watch(supabaseClientProvider);
  return ApiService(baseUrl: config.apiBaseUrl, tokenProvider: () => client.auth.currentSession?.accessToken);
});

final authRepositoryProvider = Provider<AuthRepository>(
    (ref) => AuthRepository(ref.watch(supabaseClientProvider).auth, ref.watch(apiServiceProvider)));
final storeRepositoryProvider = Provider<StoreRepository>((ref) => StoreRepository(ref.watch(apiServiceProvider)));
final catalogRepositoryProvider = Provider<CatalogRepository>((ref) => CatalogRepository(ref.watch(apiServiceProvider)));
final orderRepositoryProvider = Provider<OrderRepository>((ref) => OrderRepository(ref.watch(apiServiceProvider)));
final voiceServiceProvider = Provider<VoiceService>((ref) => createVoiceService());
