import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/product.dart';
import '../../../shared/widgets/async_view.dart';
import '../shopkeeper_providers.dart';
import '../voice_commands/command_panel.dart';
import '../voice_commands/proposal_flow.dart';

/// Shared mock catalog management. Every change becomes a proposal the shopkeeper confirms.
class CatalogManagementView extends ConsumerStatefulWidget {
  const CatalogManagementView({super.key, required this.storeId});

  final String storeId;

  @override
  ConsumerState<CatalogManagementView> createState() => _CatalogManagementViewState();
}

class _CatalogManagementViewState extends ConsumerState<CatalogManagementView> {
  String _filter = '';

  void _refresh() => ref.invalidate(manageCatalogProvider(widget.storeId));

  Future<void> _propose(Map<String, dynamic> op) async {
    try {
      final proposal = await ref.read(catalogRepositoryProvider).structuredOperation({'store_id': widget.storeId, ...op});
      if (mounted) await handleProposal(context, ref, proposal, onExecuted: _refresh);
    } catch (e) {
      if (mounted) showFeedback(context, errorMessage(e), error: true);
    }
  }

  Future<void> _editNumber(Product p, {required bool price}) async {
    final value = await showDialog<num>(
      context: context,
      builder: (_) => _NumberDialog(
        title: price ? 'New price for ${p.name}' : 'New stock for ${p.name}',
        suffix: price ? '₹ / ${p.unit}' : p.unit,
        initial: price ? p.price : p.stock,
      ),
    );
    if (value == null) return;
    await _propose(price
        ? {'operation': 'UPDATE_PRICE', 'product_id': p.id, 'price': value}
        : {'operation': 'UPDATE_STOCK', 'product_id': p.id, 'stock': value});
  }

  Future<void> _addProduct() async {
    final data = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => const _AddProductDialog());
    if (data != null) await _propose({'operation': 'ADD_PRODUCT', ...data});
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(manageCatalogProvider(widget.storeId));
    return ListView(padding: const EdgeInsets.all(16), children: [
      CommandPanel(storeId: widget.storeId, onCatalogChanged: _refresh),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search your catalog'),
            onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(key: const Key('add-product'), onPressed: _addProduct, icon: const Icon(Icons.add), label: const Text('Add')),
      ]),
      const Padding(padding: EdgeInsets.only(top: 6), child: Text('Demo catalog (sample data, resets when the server restarts).', style: TextStyle(fontSize: 12))),
      AsyncView(
        value: catalog,
        onRetry: _refresh,
        isEmpty: (l) => l.isEmpty,
        builder: (products) => Column(children: [
          for (final p in products.where((p) => _filter.isEmpty || p.displayName.toLowerCase().contains(_filter)))
            Card(
              child: ListTile(
                key: Key('manage-${p.id}'),
                enabled: p.isActive,
                title: Text(p.displayName),
                subtitle: Text('${p.price == null ? 'Price not set' : '${formatMoney(p.price)} / ${p.unit}'}${p.priceUncertain ? ' (uncertain)' : ''}'
                    ' · stock ${p.stock == null ? 'unknown' : '${formatQty(p.stock!)} ${p.unit}'}${p.isActive ? '' : ' · INACTIVE'}'),
                trailing: p.isActive
                    ? PopupMenuButton<String>(
                        onSelected: (v) => switch (v) {
                          'price' => _editNumber(p, price: true),
                          'stock' => _editNumber(p, price: false),
                          _ => _propose({'operation': 'DEACTIVATE_PRODUCT', 'product_id': p.id}),
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'price', child: Text('Update price')),
                          PopupMenuItem(value: 'stock', child: Text('Update stock')),
                          PopupMenuItem(value: 'deactivate', child: Text('Deactivate')),
                        ],
                      )
                    : null,
              ),
            ),
        ]),
      ),
    ]);
  }
}

class _NumberDialog extends StatefulWidget {
  const _NumberDialog({required this.title, required this.suffix, this.initial});

  final String title;
  final String suffix;
  final num? initial;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final _c = TextEditingController(text: widget.initial == null ? '' : formatQty(widget.initial!));
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _save() {
    final v = num.tryParse(_c.text.trim());
    if (v == null || v < 0 || v > 100000) {
      setState(() => _error = 'Enter a value between 0 and 100000');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
          decoration: InputDecoration(suffixText: widget.suffix, errorText: _error),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Propose change')),
        ],
      );
}

class _AddProductDialog extends StatefulWidget {
  const _AddProductDialog();

  @override
  State<_AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<_AddProductDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _brand = TextEditingController();
  final _category = TextEditingController(text: 'General');
  final _price = TextEditingController();
  final _stock = TextEditingController();
  String _unit = 'kg';

  @override
  void dispose() {
    for (final c in [_name, _brand, _category, _price, _stock]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _optionalNumber(String? v) => (v == null || v.isEmpty || (num.tryParse(v) != null && num.parse(v) >= 0)) ? null : 'Invalid number';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add product'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(key: const Key('new-name'), controller: _name, decoration: const InputDecoration(labelText: 'Name'), validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null),
            TextFormField(controller: _brand, decoration: const InputDecoration(labelText: 'Brand (optional)')),
            TextFormField(controller: _category, decoration: const InputDecoration(labelText: 'Category')),
            DropdownButtonFormField<String>(
              initialValue: _unit,
              decoration: const InputDecoration(labelText: 'Sold per'),
              items: [for (final u in kUnits) DropdownMenuItem(value: u, child: Text(u))],
              onChanged: (u) => setState(() => _unit = u ?? 'kg'),
            ),
            TextFormField(controller: _price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price ₹ (optional)'), validator: _optionalNumber),
            TextFormField(controller: _stock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stock (optional)'), validator: _optionalNumber),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const Key('new-submit'),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, {
              'name': _name.text.trim(),
              if (_brand.text.trim().isNotEmpty) 'brand': _brand.text.trim(),
              'category': _category.text.trim().isEmpty ? 'General' : _category.text.trim(),
              'unit': _unit,
              if (_price.text.isNotEmpty) 'price': num.parse(_price.text),
              if (_stock.text.isNotEmpty) 'stock': num.parse(_stock.text),
            });
          },
          child: const Text('Propose'),
        ),
      ],
    );
  }
}
