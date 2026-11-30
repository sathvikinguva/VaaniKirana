import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/app_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../models/store.dart';
import '../../shared/widgets/async_view.dart';
import '../auth/providers/auth_controller.dart';

final pendingMembershipsProvider =
    FutureProvider.autoDispose<List<Membership>>((ref) => ref.watch(storeRepositoryProvider).pendingMemberships());

/// Admin-only: approve or reject shopkeeper store-association requests.
class MembershipReviewScreen extends ConsumerWidget {
  const MembershipReviewScreen({super.key});

  Future<void> _review(BuildContext context, WidgetRef ref, Membership m, bool approve) async {
    try {
      await ref.read(storeRepositoryProvider).reviewMembership(m.id, approve: approve);
      ref.invalidate(pendingMembershipsProvider);
      if (context.mounted) showFeedback(context, approve ? 'Approved' : 'Rejected');
    } catch (e) {
      if (context.mounted) showFeedback(context, errorMessage(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingMembershipsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Store access requests'), actions: [
        IconButton(icon: const Icon(Icons.refresh), onPressed: () => ref.invalidate(pendingMembershipsProvider)),
        IconButton(icon: const Icon(Icons.logout), onPressed: () => ref.read(authControllerProvider.notifier).signOut()),
      ]),
      body: ResponsiveBody(
        child: AsyncView(
          value: pending,
          onRetry: () => ref.invalidate(pendingMembershipsProvider),
          isEmpty: (l) => l.isEmpty,
          empty: const MessageView(icon: Icons.task_alt, message: 'No pending requests.'),
          builder: (list) => ListView(padding: const EdgeInsets.all(16), children: [
            for (final m in list)
              Card(
                child: ListTile(
                  title: Text(m.store?.name ?? m.storeId),
                  subtitle: Text('Shopkeeper ${m.userId.substring(0, 8)}'),
                  trailing: Wrap(spacing: 8, children: [
                    OutlinedButton(onPressed: () => _review(context, ref, m, false), child: const Text('Reject')),
                    FilledButton(onPressed: () => _review(context, ref, m, true), child: const Text('Approve')),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
