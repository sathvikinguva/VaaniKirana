import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';
import '../stores/store_catalog_screen.dart';
import 'cart_controller.dart';

class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    if (cart.isEmpty) {
      return MessageView(
        icon: Icons.shopping_cart_outlined,
        message: 'Your cart is empty. Order by voice or browse a store.',
        actionLabel: 'Order by voice',
        onAction: () => context.go('/customer/voice'),
      );
    }
    final estimate = cart.values.fold<num>(0, (s, c) => s + c.estimatedSubtotal);
    final anyUncertain = cart.values.any((c) => c.hasUncertain);
    return ResponsiveBody(
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Shopping session', style: Theme.of(context).textTheme.titleLarge),
        const Text('Each store gets its own order and fulfils it independently.', style: TextStyle(fontSize: 12)),
        for (final store in cart.values) _StoreGroup(store: store),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Estimated total'),
          subtitle: anyUncertain ? const WarningText('Some prices will be confirmed by the shopkeeper') : null,
          trailing: Text(formatMoney(estimate), key: const Key('cart-total'), style: Theme.of(context).textTheme.titleMedium),
        ),
        FilledButton.icon(
          key: const Key('review-checkout'),
          onPressed: () => context.go('/customer/checkout'),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Review checkout'),
        ),
      ]),
    );
  }
}

class _StoreGroup extends ConsumerWidget {
  const _StoreGroup({required this.store});

  final StoreCart store;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.read(cartProvider.notifier);
    return Card(
      key: Key('cart-store-${store.storeId}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(store.storeName, style: Theme.of(context).textTheme.titleMedium),
          for (final l in store.lines)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.product.displayName),
              subtitle: Text('${formatQty(l.quantity)} ${l.product.unit} × '
                  '${l.product.hasReliablePrice ? formatMoney(l.product.price) : 'price TBC'}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(formatMoney(l.estimatedTotal)),
                IconButton(
                  tooltip: 'Change quantity',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final q = await askQuantity(context, l.product, initial: l.quantity);
                    if (q != null) cart.setQuantity(store.storeId, l.product.id, q);
                  },
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => cart.remove(store.storeId, l.product.id),
                ),
              ]),
            ),
          Align(alignment: Alignment.centerRight, child: Text('Subtotal: ${formatMoney(store.estimatedSubtotal)}')),
        ]),
      ),
    );
  }
}
