import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../models/order.dart';
import '../../../models/store.dart';
import '../../../services/supabase_service.dart';
import '../../../shared/widgets/async_view.dart';
import '../../auth/providers/auth_controller.dart';
import '../catalog/catalog_management_screen.dart';
import '../order_management/shop_order_card.dart';
import '../shopkeeper_providers.dart';
import '../store_onboarding/store_onboarding_screen.dart';

class ShopkeeperHome extends ConsumerWidget {
  const ShopkeeperHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memberships = ref.watch(membershipsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vaani Kirana · Shopkeeper'),
        actions: [
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => ref.invalidate(membershipsProvider)),
          IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: () => ref.read(authControllerProvider.notifier).signOut()),
        ],
      ),
      body: AsyncView(
        value: memberships,
        onRetry: () => ref.invalidate(membershipsProvider),
        builder: (list) {
          final approved = list.where((m) => m.status == MembershipStatus.APPROVED).toList();
          if (approved.isEmpty) return const StoreOnboardingScreen();
          return _StoreWorkspace(approved: approved);
        },
      ),
    );
  }
}

class _StoreWorkspace extends ConsumerWidget {
  const _StoreWorkspace({required this.approved});

  final List<Membership> approved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = ref.watch(activeStoreProvider);
    final active = approved.firstWhere((m) => m.storeId == selectedId, orElse: () => approved.first);
    return DefaultTabController(
      length: 3,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(children: [
            const Icon(Icons.storefront),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: active.storeId,
                items: [for (final m in approved) DropdownMenuItem(value: m.storeId, child: Text(m.store?.name ?? m.storeId))],
                onChanged: (id) => id == null ? null : ref.read(activeStoreProvider.notifier).select(id),
              ),
            ),
            const Chip(avatar: Icon(Icons.verified, size: 16), label: Text('Approved')),
          ]),
        ),
        const TabBar(tabs: [Tab(text: 'Orders'), Tab(text: 'Catalog'), Tab(text: 'Stores')]),
        Expanded(
          child: TabBarView(children: [
            ResponsiveBody(child: ShopOrdersView(storeId: active.storeId)),
            ResponsiveBody(child: CatalogManagementView(storeId: active.storeId)),
            const StoreOnboardingScreen(),
          ]),
        ),
      ]),
    );
  }
}

class ShopOrdersView extends ConsumerWidget {
  const ShopOrdersView({super.key, required this.storeId});

  final String storeId;

  static const _groups = <String, List<OrderStatus>>{
    'Incoming': [OrderStatus.PLACED],
    'Active': [OrderStatus.ACCEPTED, OrderStatus.PREPARING, OrderStatus.READY],
    'Completed': [OrderStatus.COMPLETED],
    'Rejected': [OrderStatus.REJECTED],
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // New/updated orders arrive via Supabase Realtime (RLS-filtered).
    ref.listen(orderUpdatesProvider, (_, _) => ref.invalidate(shopOrdersProvider(storeId)));
    final orders = ref.watch(shopOrdersProvider(storeId));
    void refresh() => ref.invalidate(shopOrdersProvider(storeId));
    return AsyncView(
      value: orders,
      onRetry: refresh,
      builder: (list) => RefreshIndicator(
        onRefresh: () => ref.refresh(shopOrdersProvider(storeId).future),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          for (final entry in _groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${entry.key} (${list.where((o) => entry.value.contains(o.status)).length})',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            for (final o in list.where((o) => entry.value.contains(o.status))) ShopOrderCard(order: o, onChanged: refresh),
          ],
          if (list.isEmpty) const MessageView(icon: Icons.inbox_outlined, message: 'No orders yet. New orders appear here automatically.'),
        ]),
      ),
    );
  }
}
