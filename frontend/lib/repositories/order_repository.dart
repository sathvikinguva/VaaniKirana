import '../models/order.dart';
import '../services/api_service.dart';

class CheckoutLineInput {
  const CheckoutLineInput({required this.productId, required this.quantity, required this.unit});

  final String productId;
  final num quantity;
  final String unit;

  Map<String, dynamic> toJson() => {'product_id': productId, 'quantity': quantity, 'unit': unit};
}

class OrderRepository {
  OrderRepository(this._api);

  final ApiService _api;

  static List<Map<String, dynamic>> _groups(Map<String, List<CheckoutLineInput>> byStore) => [
        for (final e in byStore.entries)
          {'store_id': e.key, 'items': [for (final l in e.value) l.toJson()]},
      ];

  Future<CheckoutReview> review(Map<String, List<CheckoutLineInput>> byStore) async =>
      CheckoutReview.fromJson(await _api.post('/api/checkout/review', _groups(byStore)) as Map<String, dynamic>);

  /// Creates real Supabase orders (one per store) in a single transaction.
  Future<String> confirm({required String idempotencyKey, required Map<String, List<CheckoutLineInput>> byStore, required String expectedTotal}) async {
    final res = await _api.post('/api/checkout/confirm', {
      'idempotency_key': idempotencyKey,
      'stores': _groups(byStore),
      'expected_total': expectedTotal,
    }) as Map<String, dynamic>;
    return res['checkout_session_id'] as String;
  }

  Future<List<CheckoutSession>> myCheckouts() async =>
      [for (final s in await _api.get('/api/orders') as List) CheckoutSession.fromJson(s as Map<String, dynamic>)];

  Future<List<Order>> shopOrders({String? storeId}) async {
    final data = await _api.get('/api/shopkeeper/orders', query: {'store_id': ?storeId});
    return [for (final o in data as List) Order.fromJson(o as Map<String, dynamic>)];
  }

  Future<Order> updateStatus(String orderId, OrderStatus status) async =>
      Order.fromJson(await _api.patch('/api/orders/$orderId/status', {'status': status.name}) as Map<String, dynamic>);
}
