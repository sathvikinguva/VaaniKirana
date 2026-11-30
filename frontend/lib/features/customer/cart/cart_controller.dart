import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/product.dart';
import '../../../repositories/order_repository.dart';

class CartLine {
  const CartLine({required this.product, required this.quantity});

  final Product product;
  final num quantity; // always in the product's selling unit

  num? get estimatedTotal => product.hasReliablePrice ? product.price! * quantity : null;
}

class StoreCart {
  const StoreCart({required this.storeId, required this.storeName, this.lines = const []});

  final String storeId;
  final String storeName;
  final List<CartLine> lines;

  num get estimatedSubtotal => lines.fold<num>(0, (sum, l) => sum + (l.estimatedTotal ?? 0));
  bool get hasUncertain => lines.any((l) => !l.product.hasReliablePrice);
}

/// Multi-store cart: one independent group per store.
class CartController extends Notifier<Map<String, StoreCart>> {
  @override
  Map<String, StoreCart> build() => const {};

  int get itemCount => state.values.fold(0, (n, s) => n + s.lines.length);

  void add(Product product, String storeName, num quantity) {
    if (quantity <= 0) return;
    final current = state[product.storeId] ?? StoreCart(storeId: product.storeId, storeName: storeName);
    final lines = [...current.lines];
    final i = lines.indexWhere((l) => l.product.id == product.id);
    if (i >= 0) {
      lines[i] = CartLine(product: product, quantity: lines[i].quantity + quantity);
    } else {
      lines.add(CartLine(product: product, quantity: quantity));
    }
    state = {...state, product.storeId: StoreCart(storeId: current.storeId, storeName: current.storeName, lines: lines)};
  }

  void setQuantity(String storeId, String productId, num quantity) {
    final cart = state[storeId];
    if (cart == null) return;
    if (quantity <= 0) return remove(storeId, productId);
    final lines = [for (final l in cart.lines) l.product.id == productId ? CartLine(product: l.product, quantity: quantity) : l];
    state = {...state, storeId: StoreCart(storeId: storeId, storeName: cart.storeName, lines: lines)};
  }

  void remove(String storeId, String productId) {
    final cart = state[storeId];
    if (cart == null) return;
    final lines = cart.lines.where((l) => l.product.id != productId).toList();
    final next = {...state};
    if (lines.isEmpty) {
      next.remove(storeId);
    } else {
      next[storeId] = StoreCart(storeId: storeId, storeName: cart.storeName, lines: lines);
    }
    state = next;
  }

  void clear() => state = const {};

  Map<String, List<CheckoutLineInput>> toCheckoutInput() => {
        for (final s in state.values)
          s.storeId: [for (final l in s.lines) CheckoutLineInput(productId: l.product.id, quantity: l.quantity, unit: l.product.unit)],
      };
}

final cartProvider = NotifierProvider<CartController, Map<String, StoreCart>>(CartController.new);
