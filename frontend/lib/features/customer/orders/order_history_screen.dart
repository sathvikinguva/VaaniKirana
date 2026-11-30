import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/order.dart';
import '../../../services/supabase_service.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';
import '../customer_providers.dart';

const _aggregateLabels = {
  'IN_PROGRESS': 'In progress',
  'COMPLETED': 'All completed',
  'PARTIALLY_COMPLETED': 'Partly completed',
  'PARTIALLY_REJECTED': 'Some stores rejected',
  'REJECTED': 'Rejected',
};

class OrderHistoryScreen extends ConsumerWidget {
  const OrderHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Live refresh when a store updates one of this customer's orders.
    ref.listen(orderUpdatesProvider, (_, _) => ref.invalidate(myCheckoutsProvider));
    final checkouts = ref.watch(myCheckoutsProvider);
    return ResponsiveBody(
      child: RefreshIndicator(
        onRefresh: () => ref.refresh(myCheckoutsProvider.future),
        child: AsyncView(
          value: checkouts,
          onRetry: () => ref.invalidate(myCheckoutsProvider),
          isEmpty: (l) => l.isEmpty,
          empty: const MessageView(icon: Icons.receipt_long_outlined, message: 'No orders yet.'),
          builder: (list) => ListView(padding: const EdgeInsets.all(16), children: [
            for (final c in list) CheckoutCard(session: c),
          ]),
        ),
      ),
    );
  }
}

class CheckoutCard extends StatelessWidget {
  const CheckoutCard({super.key, required this.session});

  final CheckoutSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Checkout · ${formatDateTime(session.createdAt)}', style: theme.textTheme.titleMedium)),
            Text(_aggregateLabels[session.aggregateStatus] ?? session.aggregateStatus),
          ]),
          Text('${session.orders.length} store order(s) · ${formatMoney(session.total)}', style: theme.textTheme.bodySmall),
          for (final o in session.orders)
            ExpansionTile(
              key: Key('order-${o.id}'),
              tilePadding: EdgeInsets.zero,
              title: Text(o.storeName ?? 'Store'),
              subtitle: Text('Order ${o.id.substring(0, 8)} · ${formatMoney(o.subtotal)}${o.hasUncertainPrices ? ' + TBC' : ''}'),
              trailing: StatusChip(o.status),
              children: [
                for (final i in o.items)
                  ListTile(
                    dense: true,
                    title: Text(i.productName),
                    subtitle: Text('${formatQty(i.quantity)} ${i.unit} × ${i.unitPrice == null ? 'price TBC' : formatMoney(i.unitPrice)}'),
                    trailing: Text(i.lineTotal == null ? 'TBC' : formatMoney(i.lineTotal)),
                  ),
                for (final h in o.history)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.history, size: 18),
                    title: Text(h.newStatus.name),
                    trailing: Text(formatDateTime(h.at)),
                  ),
              ],
            ),
        ]),
      ),
    );
  }
}
