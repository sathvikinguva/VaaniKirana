import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../models/store.dart';

final storesProvider = FutureProvider<List<Store>>((ref) => ref.watch(storeRepositoryProvider).listStores());

/// Stores the customer has chosen to shop from in this session.
class SelectedStores extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void toggle(String storeId) =>
      state = state.contains(storeId) ? ({...state}..remove(storeId)) : {...state, storeId};
}

final selectedStoresProvider = NotifierProvider<SelectedStores, Set<String>>(SelectedStores.new);

final storeCatalogProvider = FutureProvider.autoDispose.family<List<Product>, String>(
    (ref, storeId) => ref.watch(catalogRepositoryProvider).storeCatalog(storeId));

final myCheckoutsProvider = FutureProvider.autoDispose<List<CheckoutSession>>(
    (ref) => ref.watch(orderRepositoryProvider).myCheckouts());
