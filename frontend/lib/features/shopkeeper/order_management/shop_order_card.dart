import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/order.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';

const _actionLabels = {
  OrderStatus.ACCEPTED: 'Accept',
  OrderStatus.PREPARING: 'Start preparing',
  OrderStatus.READY: 'Mark ready',
  OrderStatus.COMPLETED: 'Complete',
  OrderStatus.REJECTED: 'Reject',
};

class ShopOrderCard extends ConsumerStatefulWidget {
  const ShopOrderCard({super.key, required this.order, required this.onChanged});

  final Order order;
  final VoidCallback onChanged;

  @override
  ConsumerState<ShopOrderCard> createState() => _ShopOrderCardState();
}

class _ShopOrderCardState extends ConsumerState<ShopOrderCard> {
  bool _busy = false;

  Future<void> _move(OrderStatus next) async {
    if (next == OrderStatus.REJECTED) {
      final ok = await confirmDialog(context, title: 'Reject this order?', content: const Text('The customer will see it as rejected. This cannot be undone.'), confirmLabel: 'Reject');
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(orderRepositoryProvider).updateStatus(widget.order.id, next);
      widget.onChanged();
    } catch (e) {
      if (mounted) showFeedback(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final next = kNextStatuses[o.status]!;
    return Card(
      key: Key('shop-order-${o.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Order ${o.id.substring(0, 8)}', style: Theme.of(context).textTheme.titleMedium)),
            StatusChip(o.status),
          ]),
          Text(formatDateTime(o.createdAt), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final i in o.items)
            Row(children: [
              Expanded(child: Text('${i.productName}  ${formatQty(i.quantity)} ${i.unit}')),
              Text(i.lineTotal == null ? 'Price TBC' : formatMoney(i.lineTotal)),
            ]),
          if (o.hasUncertainPrices) const WarningText('Some prices need your confirmation with the customer'),
          Align(alignment: Alignment.centerRight, child: Text('Subtotal ${formatMoney(o.subtotal)}')),
          if (next.isNotEmpty)
            Wrap(spacing: 8, alignment: WrapAlignment.end, children: [
              for (final n in next)
                n == OrderStatus.REJECTED
                    ? OutlinedButton(onPressed: _busy ? null : () => _move(n), child: Text(_actionLabels[n]!))
                    : FilledButton(key: Key('action-${n.name}'), onPressed: _busy ? null : () => _move(n), child: Text(_actionLabels[n]!)),
            ]),
        ]),
      ),
    );
  }
}
