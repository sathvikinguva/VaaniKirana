import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../shared/widgets/voice_input_field.dart';
import 'proposal_flow.dart';

/// Voice/text catalog commands: "Change atta price from 80 to 100 rupees", "Set rice stock to 25 kg".
class CommandPanel extends ConsumerStatefulWidget {
  const CommandPanel({super.key, required this.storeId, required this.onCatalogChanged});

  final String storeId;
  final VoidCallback onCatalogChanged;

  @override
  ConsumerState<CommandPanel> createState() => _CommandPanelState();
}

class _CommandPanelState extends ConsumerState<CommandPanel> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run({String? contextProductId}) async {
    final text = _text.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Say or type a command.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final proposal = await ref.read(catalogRepositoryProvider).shopkeeperCommand(widget.storeId, text, contextProductId: contextProductId);
      if (!mounted) return;
      setState(() => _busy = false);
      final picked = await handleProposal(context, ref, proposal, onExecuted: widget.onCatalogChanged);
      // Clarified product: re-run the same command bound to that product.
      if (picked != null && mounted && proposal.status == 'NEEDS_CLARIFICATION') await _run(contextProductId: picked.id);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Voice command', style: Theme.of(context).textTheme.titleMedium),
          const Text('e.g. "Add Aashirvaad atta, 5 kg" · "Find Tata Salt" · "Change atta price from 80 to 100 rupees" · '
              '"Set rice stock to 25 kg" · "Deactivate Tata Salt"', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          VoiceInputField(controller: _text, hint: 'Speak or type a catalog command', onSubmit: _run, busy: _busy, submitLabel: 'Propose'),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
      ),
    );
  }
}
