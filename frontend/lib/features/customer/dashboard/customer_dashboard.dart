import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../auth/providers/auth_controller.dart';
import '../customer_providers.dart';
import '../stores/store_selector.dart';

class CustomerDashboard extends ConsumerWidget {
  const CustomerDashboard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(authControllerProvider).profile;
    final selected = ref.watch(selectedStoresProvider);
    final theme = Theme.of(context);
    return ResponsiveBody(
      child: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(storesProvider);
          ref.invalidate(myCheckoutsProvider);
        },
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Namaskaram${profile?.fullName.isNotEmpty == true ? ', ${profile!.fullName}' : ''}!', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          const Text('Pick your stores, then say what you need — in Telugu or English.'),
          const SizedBox(height: 16),
          Card(
            color: theme.colorScheme.primaryContainer,
            child: ListTile(
              key: const Key('voice-cta'),
              leading: const Icon(Icons.mic, size: 32),
              title: const Text('Order by voice'),
              subtitle: Text(selected.isEmpty ? 'Select at least one store first' : '${selected.length} store(s) selected'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/customer/voice'),
            ),
          ),
          const SizedBox(height: 16),
          Text('Stores', style: theme.textTheme.titleMedium),
          const Text('Select one or more stores. You can buy from several in one checkout.'),
          const StoreSelector(),
          const SizedBox(height: 16),
          Text('Active orders', style: theme.textTheme.titleMedium),
          const _ActiveOrders(),
        ]),
      ),
    );
  }
}

class _ActiveOrders extends ConsumerWidget {
  const _ActiveOrders();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checkouts = ref.watch(myCheckoutsProvider);
    return AsyncView(
      value: checkouts,
      onRetry: () => ref.invalidate(myCheckoutsProvider),
      isEmpty: (list) => !list.any((c) => c.isActive),
      empty: const Padding(padding: EdgeInsets.all(8), child: Text('No active orders.')),
      builder: (list) => Column(children: [
        for (final c in list.where((c) => c.isActive))
          for (final o in c.orders)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(o.storeName ?? 'Store'),
              subtitle: Text('${formatDateTime(o.createdAt)} · ${formatMoney(o.subtotal)}'),
              trailing: StatusChip(o.status),
              onTap: () => context.go('/customer/orders'),
            ),
      ]),
    );
  }
}
