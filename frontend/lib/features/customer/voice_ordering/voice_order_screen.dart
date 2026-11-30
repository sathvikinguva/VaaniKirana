import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/ai.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/voice_input_field.dart';
import '../cart/cart_controller.dart';
import '../customer_providers.dart';
import '../product_matching/item_match_card.dart';

class MatchRow {
  MatchRow(this.match) : selectedProductId = match.status == 'matched' ? match.candidates.first.product.id : null;

  ItemMatch match;
  String? selectedProductId;
  bool added = false;

  MatchCandidate? get selected => match.candidates.where((c) => c.product.id == selectedProductId).firstOrNull;
}

class VoiceOrderScreen extends ConsumerStatefulWidget {
  const VoiceOrderScreen({super.key});

  @override
  ConsumerState<VoiceOrderScreen> createState() => _VoiceOrderScreenState();
}

class _VoiceOrderScreenState extends ConsumerState<VoiceOrderScreen> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _message;
  String? _source;
  List<MatchRow> _rows = [];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _parse() async {
    final text = _text.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Please speak or type what you need.');
      return;
    }
    final storeIds = ref.read(selectedStoresProvider).toList();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref.read(catalogRepositoryProvider).parseCustomerRequest(text, storeIds);
      setState(() {
        _rows = [for (final m in result.matches) MatchRow(m)];
        _message = result.message;
        _source = result.source;
      });
    } catch (e) {
      setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rematch(int index, ExtractedItem edited) async {
    try {
      final storeIds = ref.read(selectedStoresProvider).toList();
      final [match] = await ref.read(catalogRepositoryProvider).matchItems([edited], storeIds);
      setState(() => _rows[index] = MatchRow(match));
    } catch (e) {
      if (mounted) showFeedback(context, errorMessage(e), error: true);
    }
  }

  void _addRow(MatchRow row) {
    final c = row.selected;
    if (c == null || c.quantityInProductUnit == null) return;
    ref.read(cartProvider.notifier).add(c.product, c.storeName, c.quantityInProductUnit!);
    setState(() => row.added = true);
  }

  void _addAllReady() {
    var n = 0;
    for (final r in _rows) {
      if (!r.added && isRowReady(r)) {
        _addRow(r);
        n++;
      }
    }
    showFeedback(context, n == 0 ? 'Nothing ready to add yet' : 'Added $n item(s) to cart');
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedStoresProvider);
    final theme = Theme.of(context);
    if (selected.isEmpty) {
      return MessageView(
        icon: Icons.store_outlined,
        message: 'Select at least one store before ordering by voice.',
        actionLabel: 'Choose stores',
        onAction: () => context.go('/customer'),
      );
    }
    final ready = _rows.where((r) => !r.added && isRowReady(r)).length;
    return ResponsiveBody(
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('What do you need?', style: theme.textTheme.titleLarge),
        Text('Shopping from ${selected.length} store(s). Example: "నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు కావాలి"',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        VoiceInputField(
          controller: _text,
          hint: 'e.g. 1 kg rice, 2 litres milk',
          onSubmit: _parse,
          busy: _busy,
          submitLabel: 'Find products',
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
        if (_message != null && _message!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!, key: const Key('parse-message'))),
        if (_source == 'deterministic' && _rows.isNotEmpty)
          const Padding(padding: EdgeInsets.only(top: 4), child: Text('Understood with the offline parser — please double-check items.', style: TextStyle(fontSize: 12))),
        const SizedBox(height: 8),
        for (var i = 0; i < _rows.length; i++)
          ItemMatchCard(
            key: ValueKey('match-$i-${_rows[i].match.item.name}'),
            row: _rows[i],
            onSelect: (id) => setState(() => _rows[i].selectedProductId = id),
            onEdit: (edited) => _rematch(i, edited),
            onAdd: () => _addRow(_rows[i]),
            onBrowse: () => context.go('/customer'),
          ),
        if (_rows.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: ready == 0 ? null : _addAllReady, child: Text('Add $ready ready item(s)'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: () => context.go('/customer/cart'), child: const Text('Go to cart'))),
          ]),
        ],
      ]),
    );
  }
}

bool isRowReady(MatchRow r) {
  final c = r.selected;
  return c != null && c.quantityInProductUnit != null && c.product.availability != 'out_of_stock';
}
