import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/async_view.dart';
import '../customer_providers.dart';

class StoreSelector extends ConsumerWidget {
  const StoreSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stores = ref.watch(storesProvider);
    final selected = ref.watch(selectedStoresProvider);
    return AsyncView(
      value: stores,
      onRetry: () => ref.invalidate(storesProvider),
      isEmpty: (s) => s.isEmpty,
      empty: const MessageView(icon: Icons.store_outlined, message: 'No stores are available yet.'),
      builder: (list) => Column(children: [
        for (final s in list)
          Card(
            child: CheckboxListTile(
              key: Key('store-${s.id}'),
              value: selected.contains(s.id),
              onChanged: (_) => ref.read(selectedStoresProvider.notifier).toggle(s.id),
              title: Text(s.name),
              subtitle: Text([s.description, s.address, s.city].where((x) => x.isNotEmpty).join(' · ')),
              secondary: IconButton(
                tooltip: 'Browse products',
                icon: const Icon(Icons.storefront),
                onPressed: () => context.go('/customer/store/${s.id}'),
              ),
            ),
          ),
      ]),
    );
  }
}
