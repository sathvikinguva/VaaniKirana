import '../core/utils/formatters.dart';

enum OrderStatus { PLACED, ACCEPTED, PREPARING, READY, COMPLETED, REJECTED } // ignore: constant_identifier_names

/// Mirrors the backend lifecycle; the server is authoritative.
const Map<OrderStatus, List<OrderStatus>> kNextStatuses = {
  OrderStatus.PLACED: [OrderStatus.ACCEPTED, OrderStatus.REJECTED],
  OrderStatus.ACCEPTED: [OrderStatus.PREPARING, OrderStatus.REJECTED],
  OrderStatus.PREPARING: [OrderStatus.READY],
  OrderStatus.READY: [OrderStatus.COMPLETED],
  OrderStatus.COMPLETED: [],
  OrderStatus.REJECTED: [],
};

class OrderItem {
  const OrderItem({required this.productName, required this.quantity, required this.unit, this.unitPrice, this.lineTotal});

  final String productName;
  final num quantity;
  final String unit;
  final num? unitPrice;
  final num? lineTotal;

  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
        productName: j['product_name'] as String,
        quantity: parseNum(j['quantity'])!,
        unit: j['unit'] as String,
        unitPrice: parseNum(j['unit_price']),
        lineTotal: parseNum(j['line_total']),
      );
}

class StatusChange {
  const StatusChange({required this.newStatus, required this.at, this.oldStatus});

  final OrderStatus? oldStatus;
  final OrderStatus newStatus;
  final DateTime at;

  factory StatusChange.fromJson(Map<String, dynamic> j) => StatusChange(
        oldStatus: j['old_status'] == null ? null : OrderStatus.values.byName(j['old_status'] as String),
        newStatus: OrderStatus.values.byName(j['new_status'] as String),
        at: DateTime.parse(j['created_at'] as String),
      );
}

class Order {
  const Order({
    required this.id,
    required this.checkoutSessionId,
    required this.storeId,
    required this.status,
    required this.subtotal,
    required this.createdAt,
    this.storeName,
    this.hasUncertainPrices = false,
    this.items = const [],
    this.history = const [],
  });

  final String id;
  final String checkoutSessionId;
  final String storeId;
  final String? storeName;
  final OrderStatus status;
  final num subtotal;
  final bool hasUncertainPrices;
  final DateTime createdAt;
  final List<OrderItem> items;
  final List<StatusChange> history;

  factory Order.fromJson(Map<String, dynamic> j) => Order(
        id: j['id'] as String,
        checkoutSessionId: j['checkout_session_id'] as String,
        storeId: j['store_id'] as String,
        storeName: j['store_name'] as String?,
        status: OrderStatus.values.byName(j['status'] as String),
        subtotal: parseNum(j['subtotal'])!,
        hasUncertainPrices: (j['has_uncertain_prices'] as bool?) ?? false,
        createdAt: DateTime.parse(j['created_at'] as String),
        items: [for (final i in (j['items'] as List? ?? [])) OrderItem.fromJson(i as Map<String, dynamic>)],
        history: [for (final h in (j['history'] as List? ?? [])) StatusChange.fromJson(h as Map<String, dynamic>)],
      );
}

class CheckoutSession {
  const CheckoutSession({required this.id, required this.aggregateStatus, required this.total, required this.createdAt, required this.orders});

  final String id;
  final String aggregateStatus;
  final num total;
  final DateTime createdAt;
  final List<Order> orders;

  bool get isActive => orders.any((o) => o.status != OrderStatus.COMPLETED && o.status != OrderStatus.REJECTED);

  factory CheckoutSession.fromJson(Map<String, dynamic> j) => CheckoutSession(
        id: j['id'] as String,
        aggregateStatus: j['aggregate_status'] as String,
        total: parseNum(j['total_amount'])!,
        createdAt: DateTime.parse(j['created_at'] as String),
        orders: [for (final o in (j['orders'] as List)) Order.fromJson(o as Map<String, dynamic>)],
      );
}

// ---- checkout review (server computed) ----
class ReviewLine {
  const ReviewLine({required this.productId, required this.productName, required this.quantity, required this.unit, this.unitPrice, this.lineTotal, this.priceUncertain = false, this.warnings = const []});

  final String productId;
  final String productName;
  final num quantity;
  final String unit;
  final num? unitPrice;
  final num? lineTotal;
  final bool priceUncertain;
  final List<String> warnings;

  factory ReviewLine.fromJson(Map<String, dynamic> j) => ReviewLine(
        productId: j['product_id'] as String,
        productName: j['product_name'] as String,
        quantity: parseNum(j['quantity'])!,
        unit: j['unit'] as String,
        unitPrice: parseNum(j['unit_price']),
        lineTotal: parseNum(j['line_total']),
        priceUncertain: (j['price_uncertain'] as bool?) ?? false,
        warnings: [for (final w in (j['warnings'] as List? ?? [])) w as String],
      );
}

class ReviewStoreGroup {
  const ReviewStoreGroup({required this.storeId, required this.storeName, required this.items, required this.subtotal, this.hasUncertainPrices = false});

  final String storeId;
  final String storeName;
  final List<ReviewLine> items;
  final num subtotal;
  final bool hasUncertainPrices;

  factory ReviewStoreGroup.fromJson(Map<String, dynamic> j) => ReviewStoreGroup(
        storeId: j['store_id'] as String,
        storeName: j['store_name'] as String,
        items: [for (final i in (j['items'] as List)) ReviewLine.fromJson(i as Map<String, dynamic>)],
        subtotal: parseNum(j['subtotal'])!,
        hasUncertainPrices: (j['has_uncertain_prices'] as bool?) ?? false,
      );
}

class CheckoutReview {
  const CheckoutReview({required this.stores, required this.total, required this.warnings, required this.canConfirm, this.rawTotal = '0.00'});

  final List<ReviewStoreGroup> stores;
  final num total;
  final String rawTotal; // exact decimal string echoed back on confirm
  final List<String> warnings;
  final bool canConfirm;

  factory CheckoutReview.fromJson(Map<String, dynamic> j) => CheckoutReview(
        stores: [for (final s in (j['stores'] as List)) ReviewStoreGroup.fromJson(s as Map<String, dynamic>)],
        total: parseNum(j['total'])!,
        rawTotal: j['total'].toString(),
        warnings: [for (final w in (j['warnings'] as List? ?? [])) w as String],
        canConfirm: j['can_confirm'] as bool,
      );
}
