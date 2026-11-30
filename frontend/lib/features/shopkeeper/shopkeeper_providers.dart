import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../models/store.dart';

final membershipsProvider = FutureProvider.autoDispose<List<Membership>>((ref) => ref.watch(storeRepositoryProvider).myMemberships());

/// The approved store currently being managed (null = first approved store).
class ActiveStore extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String storeId) => state = storeId;
}

final activeStoreProvider = NotifierProvider<ActiveStore, String?>(ActiveStore.new);

final shopOrdersProvider = FutureProvider.autoDispose.family<List<Order>, String>(
    (ref, storeId) => ref.watch(orderRepositoryProvider).shopOrders(storeId: storeId));

final manageCatalogProvider = FutureProvider.autoDispose.family<List<Product>, String>(
    (ref, storeId) => ref.watch(catalogRepositoryProvider).storeCatalog(storeId, includeInactive: true));
