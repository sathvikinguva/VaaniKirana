import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/store.dart';
import '../../../shared/widgets/async_view.dart';
import '../../customer/customer_providers.dart';
import '../shopkeeper_providers.dart';

/// Shopkeepers request association with a preconfigured store; an admin approves it.
class StoreOnboardingScreen extends ConsumerWidget {
  const StoreOnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stores = ref.watch(storesProvider);
    final memberships = ref.watch(membershipsProvider);
    final byStore = {for (final m in memberships.value ?? const <Membership>[]) m.storeId: m};
    return ResponsiveBody(
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Your stores', style: Theme.of(context).textTheme.titleLarge),
        const Text('Request access to the store you run. An administrator must approve it before you can manage orders or the catalog.'),
        const SizedBox(height: 12),
        AsyncView(
          value: stores,
          onRetry: () => ref.invalidate(storesProvider),
          builder: (list) => Column(children: [
            for (final s in list) _StoreRequestTile(store: s, membership: byStore[s.id]),
          ]),
        ),
      ]),
    );
  }
}

class _StoreRequestTile extends ConsumerStatefulWidget {
  const _StoreRequestTile({required this.store, this.membership});

  final Store store;
  final Membership? membership;

  @override
  ConsumerState<_StoreRequestTile> createState() => _StoreRequestTileState();
}

class _StoreRequestTileState extends ConsumerState<_StoreRequestTile> {
  bool _busy = false;

  Future<void> _request() async {
    setState(() => _busy = true);
    try {
      await ref.read(storeRepositoryProvider).requestMembership(widget.store.id);
      ref.invalidate(membershipsProvider);
      if (mounted) showFeedback(context, 'Request sent for ${widget.store.name}');
    } catch (e) {
      if (mounted) showFeedback(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.membership?.status;
    final Widget trailing = switch (status) {
      MembershipStatus.APPROVED => const Chip(avatar: Icon(Icons.verified, size: 16), label: Text('Approved')),
      MembershipStatus.PENDING => const Chip(avatar: Icon(Icons.hourglass_top, size: 16), label: Text('Pending approval')),
      MembershipStatus.REJECTED => OutlinedButton(onPressed: _busy ? null : _request, child: const Text('Rejected · Request again')),
      null => FilledButton(key: Key('request-${widget.store.id}'), onPressed: _busy ? null : _request, child: const Text('Request access')),
    };
    return Card(
      child: ListTile(
        title: Text(widget.store.name),
        subtitle: Text('${widget.store.address}, ${widget.store.city}'),
        trailing: trailing,
      ),
    );
  }
}
