import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:vaani_kirana/core/providers.dart';
import 'package:vaani_kirana/models/ai.dart';
import 'package:vaani_kirana/models/order.dart';
import 'package:vaani_kirana/models/product.dart';
import 'package:vaani_kirana/models/store.dart';
import 'package:vaani_kirana/repositories/catalog_repository.dart';
import 'package:vaani_kirana/repositories/order_repository.dart';
import 'package:vaani_kirana/repositories/store_repository.dart';
import 'package:vaani_kirana/services/supabase_service.dart';
import 'package:vaani_kirana/services/voice_service.dart';

const storeA = '11111111-1111-4111-8111-111111111111';
const storeB = '22222222-2222-4222-8222-222222222222';

const rice = Product(id: 'slk-rice', storeId: storeA, name: 'Sona Masoori Rice', unit: 'kg', category: 'Grains', price: 60, stock: 50);
const riceB = Product(id: 'sai-rice', storeId: storeB, name: 'Lalitha Rice', unit: 'kg', category: 'Grains', price: 58, stock: 3);
const milk = Product(id: 'sai-milk', storeId: storeB, name: 'Heritage Milk', unit: 'litre', category: 'Dairy', price: 30, stock: 40);
const tomato = Product(id: 'sai-tomato', storeId: storeB, name: 'Tomatoes', unit: 'kg', category: 'Veg', priceUncertain: true, availability: 'uncertain');

class FakeStoreRepository implements StoreRepository {
  List<Membership> memberships = [];

  @override
  Future<List<Store>> listStores() async => const [
        Store(id: storeA, name: 'Sri Lakshmi Kirana', city: 'Hyderabad'),
        Store(id: storeB, name: 'Sai General Store', city: 'Hyderabad'),
      ];

  @override
  Future<List<Membership>> myMemberships() async => memberships;

  @override
  Future<Membership> requestMembership(String storeId) async {
    final m = Membership(id: 'm1', storeId: storeId, status: MembershipStatus.PENDING);
    memberships = [m];
    return m;
  }

  @override
  Future<List<Membership>> pendingMemberships() async => [];

  @override
  Future<Membership> reviewMembership(String membershipId, {required bool approve}) => throw UnimplementedError();
}

class FakeCatalogRepository implements CatalogRepository {
  final List<String> calls = [];
  List<String> confirmed = [];

  @override
  Future<List<Product>> storeCatalog(String storeId, {String? query, bool includeInactive = false}) async =>
      [rice, riceB, milk].where((p) => p.storeId == storeId).toList();

  @override
  Future<ParseResult> parseCustomerRequest(String text, List<String> storeIds) async {
    calls.add('parse:$text');
    return const ParseResult(source: 'deterministic', items: [], message: '1 item(s) need your attention before adding to the cart.', matches: [
      ItemMatch(item: ExtractedItem(name: 'rice', quantity: 1, unit: 'kg'), status: 'ambiguous', message: 'Several products match', candidates: [
        MatchCandidate(product: rice, storeName: 'Sri Lakshmi Kirana', score: 100, quantityInProductUnit: 1),
        MatchCandidate(product: riceB, storeName: 'Sai General Store', score: 100, quantityInProductUnit: 1),
      ]),
      ItemMatch(item: ExtractedItem(name: 'milk', quantity: 2, unit: 'litre'), status: 'matched', candidates: [
        MatchCandidate(product: milk, storeName: 'Sai General Store', score: 100, quantityInProductUnit: 2),
      ]),
    ]);
  }

  @override
  Future<List<ItemMatch>> matchItems(List<ExtractedItem> items, List<String> storeIds) async {
    calls.add('match:${items.first.name}:${items.first.quantity}');
    return [
      ItemMatch(item: items.first, status: 'matched', candidates: [
        MatchCandidate(product: milk, storeName: 'Sai General Store', score: 100, quantityInProductUnit: items.first.quantity),
      ]),
    ];
  }

  @override
  Future<Proposal> shopkeeperCommand(String storeId, String text, {String? contextProductId}) async => Proposal(
        operationId: 'op-1',
        operationType: 'UPDATE_PRICE',
        status: 'PENDING',
        summary: 'Change price of Aashirvaad Atta from ₹80 to ₹100 per kg',
        currentValue: '₹80',
        proposedValue: '₹100',
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );

  @override
  Future<Proposal> structuredOperation(Map<String, dynamic> operation) => throw UnimplementedError();

  @override
  Future<OperationResult> confirmOperation(String operationId) async {
    confirmed.add(operationId);
    return const OperationResult(status: 'EXECUTED', message: 'Change price of Aashirvaad Atta');
  }

  @override
  Future<OperationResult> rejectOperation(String operationId) async => const OperationResult(status: 'REJECTED', message: 'Discarded');
}

class FakeOrderRepository implements OrderRepository {
  final List<Map<String, Object?>> confirmCalls = [];
  final List<String> statusCalls = [];
  List<CheckoutSession> sessions = [];

  @override
  Future<CheckoutReview> review(Map<String, List<CheckoutLineInput>> byStore) async => const CheckoutReview(
        canConfirm: true,
        total: 90,
        rawTotal: '90.00',
        warnings: ['Tomatoes at Sai General Store: price will be confirmed by the shopkeeper'],
        stores: [
          ReviewStoreGroup(storeId: storeA, storeName: 'Sri Lakshmi Kirana', subtotal: 60, items: [
            ReviewLine(productId: 'slk-rice', productName: 'Sona Masoori Rice', quantity: 1, unit: 'kg', unitPrice: 60, lineTotal: 60),
          ]),
          ReviewStoreGroup(storeId: storeB, storeName: 'Sai General Store', subtotal: 30, hasUncertainPrices: true, items: [
            ReviewLine(productId: 'sai-milk', productName: 'Heritage Milk', quantity: 1, unit: 'litre', unitPrice: 30, lineTotal: 30),
            ReviewLine(productId: 'sai-tomato', productName: 'Tomatoes', quantity: 1, unit: 'kg', priceUncertain: true),
          ]),
        ],
      );

  @override
  Future<String> confirm({required String idempotencyKey, required Map<String, List<CheckoutLineInput>> byStore, required String expectedTotal}) async {
    confirmCalls.add({'key': idempotencyKey, 'stores': byStore.keys.toList(), 'total': expectedTotal});
    return 'session-1';
  }

  @override
  Future<List<CheckoutSession>> myCheckouts() async => sessions;

  @override
  Future<List<Order>> shopOrders({String? storeId}) async => [];

  @override
  Future<Order> updateStatus(String orderId, OrderStatus status) async {
    statusCalls.add('$orderId:${status.name}');
    return Order(id: orderId, checkoutSessionId: 's', storeId: storeA, status: status, subtotal: 0, createdAt: DateTime(2026));
  }
}

class FakeVoiceService implements VoiceService {
  @override
  bool get isSupported => false;
  @override
  bool get isListening => false;
  @override
  void start({required String languageTag, required void Function(String text, bool isFinal) onResult, required void Function(String message) onError, required void Function() onEnd}) {}
  @override
  void stop() {}
}

class Fakes {
  final store = FakeStoreRepository();
  final catalog = FakeCatalogRepository();
  final orders = FakeOrderRepository();

  List<Override> get overrides => [
        storeRepositoryProvider.overrideWithValue(store),
        catalogRepositoryProvider.overrideWithValue(catalog),
        orderRepositoryProvider.overrideWithValue(orders),
        voiceServiceProvider.overrideWithValue(FakeVoiceService()),
        orderUpdatesProvider.overrideWith((ref) => const Stream<int>.empty()),
      ];
}

/// Pumps [child] inside a ProviderScope with fakes and a Material app.
Future<ProviderContainer> pumpWithFakes(dynamic tester, Fakes fakes, Widget child, {ProviderContainer? container}) async {
  container ??= ProviderContainer(overrides: [...fakes.overrides], retry: (_, _) => null);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => Scaffold(body: child)),
        for (final p in ['/customer', '/customer/orders', '/customer/cart', '/customer/voice'])
          GoRoute(path: p, builder: (_, _) => Scaffold(body: Text('route:$p'))),
      ]),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}
