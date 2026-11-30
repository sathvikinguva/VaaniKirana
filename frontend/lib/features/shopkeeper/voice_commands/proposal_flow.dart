import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/ai.dart';
import '../../../models/product.dart';
import '../../../shared/widgets/async_view.dart';

/// Presents a backend proposal. Changes execute ONLY when the shopkeeper confirms.
/// Returns the product the user picked when clarification was needed.
Future<Product?> handleProposal(BuildContext context, WidgetRef ref, Proposal proposal, {required VoidCallback onExecuted}) async {
  switch (proposal.status) {
    case 'PENDING':
      final decision = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProposalDialog(proposal: proposal),
      );
      if (!context.mounted || decision == null) return null;
      final repo = ref.read(catalogRepositoryProvider);
      try {
        final result = decision ? await repo.confirmOperation(proposal.operationId!) : await repo.rejectOperation(proposal.operationId!);
        if (!context.mounted) return null;
        if (result.status == 'EXECUTED') {
          showFeedback(context, 'Done: ${result.message}');
          onExecuted();
        } else if (result.status == 'FAILED') {
          showFeedback(context, 'Not applied: ${result.message}', error: true);
        } else {
          showFeedback(context, 'Proposal discarded');
        }
      } catch (e) {
        if (context.mounted) showFeedback(context, errorMessage(e), error: true);
      }
      return null;
    case 'NEEDS_CLARIFICATION':
    case 'SEARCH_RESULTS':
      return showDialog<Product>(context: context, builder: (_) => _CandidatesDialog(proposal: proposal));
    default:
      return null;
  }
}

class ProposalDialog extends StatelessWidget {
  const ProposalDialog({super.key, required this.proposal});

  final Proposal proposal;

  @override
  Widget build(BuildContext context) {
    final p = proposal;
    return AlertDialog(
      title: const Text('Confirm catalog change'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(p.summary, key: const Key('proposal-summary')),
        const SizedBox(height: 12),
        if (p.currentValue != null || p.proposedValue != null)
          Table(columnWidths: const {0: IntrinsicColumnWidth()}, children: [
            if (p.product != null) _row('Product', p.product!.displayName),
            if (p.currentValue != null) _row('Current', p.currentValue!),
            if (p.proposedValue != null) _row('New', p.proposedValue!),
          ]),
        if (p.expiresAt != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text('Expires ${formatDateTime(p.expiresAt!)}', style: Theme.of(context).textTheme.bodySmall)),
      ]),
      actions: [
        TextButton(key: const Key('proposal-reject'), onPressed: () => Navigator.pop(context, false), child: const Text('Discard')),
        FilledButton(key: const Key('proposal-confirm'), onPressed: () => Navigator.pop(context, true), child: const Text('Confirm change')),
      ],
    );
  }

  TableRow _row(String k, String v) => TableRow(children: [
        Padding(padding: const EdgeInsets.only(right: 12, bottom: 4), child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(v)),
      ]);
}

class _CandidatesDialog extends StatelessWidget {
  const _CandidatesDialog({required this.proposal});

  final Proposal proposal;

  @override
  Widget build(BuildContext context) {
    final selectable = proposal.status == 'NEEDS_CLARIFICATION';
    return AlertDialog(
      title: Text(selectable ? 'Which product?' : 'Search results'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(proposal.summary),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final c in proposal.candidates)
                ListTile(
                  title: Text(c.displayName),
                  subtitle: Text('${c.hasReliablePrice ? '${formatMoney(c.price)} / ${c.unit}' : 'Price not set'} · '
                      'stock ${c.stock == null ? 'unknown' : '${formatQty(c.stock!)} ${c.unit}'}${c.isActive ? '' : ' · inactive'}'),
                  onTap: selectable ? () => Navigator.pop(context, c) : null,
                ),
            ]),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
