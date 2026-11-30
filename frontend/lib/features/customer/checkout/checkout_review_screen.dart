import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/order.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';
import '../cart/cart_controller.dart';
import '../customer_providers.dart';

/// Server-computed review of the whole multi-store checkout. Orders are created only
/// after the customer explicitly confirms.
class CheckoutReviewScreen extends ConsumerStatefulWidget {
  const CheckoutReviewScreen({super.key});

  @override
  ConsumerState<CheckoutReviewScreen> createState() => _CheckoutReviewScreenState();
}

class _CheckoutReviewScreenState extends ConsumerState<CheckoutReviewScreen> {
  // One key per review: retries after a network failure cannot create duplicate orders.
  final String _idempotencyKey = const Uuid().v4();
  late Future<CheckoutReview> _review;
  bool _acknowledged = false;
  bool _placing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _review = ref.read(orderRepositoryProvider).review(ref.read(cartProvider.notifier).toCheckoutInput());
  }

  Future<void> _confirm(CheckoutReview review) async {
    final ok = await confirmDialog(
      context,
      title: 'Place ${review.stores.length} order(s)?',
      content: Text('Total ${formatMoney(review.total)}'
          '${review.stores.any((s) => s.hasUncertainPrices) ? ' plus items whose price the shopkeeper will confirm' : ''}.\n'
          'Each store will receive its own order.'),
      confirmLabel: 'Place order',
    );
    if (!ok || !mounted) return;
    setState(() => _placing = true);
    try {
      await ref.read(orderRepositoryProvider).confirm(
            idempotencyKey: _idempotencyKey,
            byStore: ref.read(cartProvider.notifier).toCheckoutInput(),
            expectedTotal: review.rawTotal,
          );
      ref.read(cartProvider.notifier).clear();
      ref.invalidate(myCheckoutsProvider);
      if (!mounted) return;
      showFeedback(context, 'Order placed! Each store will process its part.');
      context.go('/customer/orders');
    } on AppException catch (e) {
      if (!mounted) return;
      showFeedback(context, e.message, error: true);
      if (e.isStaleReview) setState(_load);
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(cartProvider).isEmpty) {
      return MessageView(icon: Icons.shopping_cart_outlined, message: 'Your cart is empty.', actionLabel: 'Back to home', onAction: () => context.go('/customer'));
    }
    return FutureBuilder<CheckoutReview>(
      future: _review,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snap.hasError) {
          return MessageView(icon: Icons.error_outline, message: errorMessage(snap.error!), actionLabel: 'Retry', onAction: () => setState(_load));
        }
        final review = snap.data!;
        return ResponsiveBody(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text('Review your checkout', style: Theme.of(context).textTheme.titleLarge),
            const Text('Prices are sample catalog prices.', style: TextStyle(fontSize: 12)),
            for (final g in review.stores) _ReviewGroup(group: g),
            if (review.warnings.isNotEmpty)
              Card(
                color: Colors.orange.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final w in review.warnings) WarningText(w)]),
                ),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Total'),
              trailing: Text(formatMoney(review.total), key: const Key('review-total'), style: Theme.of(context).textTheme.titleLarge),
            ),
            CheckboxListTile(
              key: const Key('ack-checkbox'),
              contentPadding: EdgeInsets.zero,
              value: _acknowledged,
              onChanged: review.canConfirm ? (v) => setState(() => _acknowledged = v ?? false) : null,
              title: const Text('I have reviewed all items, quantities and stores.'),
            ),
            if (!review.canConfirm) const Text('Fix the issues above (edit quantities in the cart) before placing the order.'),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('place-order'),
              onPressed: review.canConfirm && _acknowledged && !_placing ? () => _confirm(review) : null,
              child: _placing ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Confirm & place order'),
            ),
            TextButton(onPressed: () => context.go('/customer/cart'), child: const Text('Back to cart')),
          ]),
        );
      },
    );
  }
}

class _ReviewGroup extends StatelessWidget {
  const _ReviewGroup({required this.group});

  final ReviewStoreGroup group;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(group.storeName, style: Theme.of(context).textTheme.titleMedium),
          for (final l in group.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${l.productName}  ${formatQty(l.quantity)} ${l.unit}')),
                  Text(l.priceUncertain ? 'Price TBC' : formatMoney(l.lineTotal)),
                ]),
                if (l.priceUncertain && l.unitPrice != null) WarningText('Indicative ${formatMoney(l.unitPrice)} / ${l.unit} — not guaranteed'),
                for (final w in l.warnings) WarningText(w),
              ]),
            ),
          const Divider(),
          Align(alignment: Alignment.centerRight, child: Text('Subtotal: ${formatMoney(group.subtotal)}')),
        ]),
      ),
    );
  }
}
