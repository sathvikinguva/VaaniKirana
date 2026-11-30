import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart';
import '../../../models/ai.dart';
import '../../../models/product.dart';
import '../../../shared/widgets/status_chip.dart';
import '../voice_ordering/voice_order_screen.dart';

/// One extracted item: editable quantity/unit/name, candidate selection and warnings.
class ItemMatchCard extends StatelessWidget {
  const ItemMatchCard({super.key, required this.row, required this.onSelect, required this.onEdit, required this.onAdd, required this.onBrowse});

  final MatchRow row;
  final ValueChanged<String> onSelect;
  final ValueChanged<ExtractedItem> onEdit;
  final VoidCallback onAdd;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final m = row.match;
    final item = m.item;
    final theme = Theme.of(context);
    final qtyText = item.quantity == null ? 'quantity?' : '${formatQty(item.quantity!)} ${item.unit ?? ''}'.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${item.name} — $qtyText', style: theme.textTheme.titleMedium)),
            IconButton(
              key: const Key('edit-item'),
              tooltip: 'Edit item',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final edited = await showDialog<ExtractedItem>(context: context, builder: (_) => EditItemDialog(item: item));
                if (edited != null) onEdit(edited);
              },
            ),
          ]),
          if (m.message.isNotEmpty) Text(m.message, style: TextStyle(color: m.status == 'not_found' ? theme.colorScheme.error : null)),
          if (m.status == 'not_found')
            TextButton.icon(onPressed: onBrowse, icon: const Icon(Icons.search), label: const Text('Browse store catalogs')),
          for (final c in m.candidates)
            ListTile(
              key: Key('candidate-${c.product.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              selected: row.selectedProductId == c.product.id,
              leading: Icon(row.selectedProductId == c.product.id ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              onTap: row.added ? null : () => onSelect(c.product.id),
              title: Text('${c.product.displayName} · ${c.storeName}'),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_priceLine(c)),
                for (final w in c.warnings) WarningText(w),
              ]),
            ),
          if (m.candidates.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: row.added
                  ? const Chip(avatar: Icon(Icons.check, size: 16), label: Text('In cart'))
                  : FilledButton.tonal(
                      key: const Key('add-item'),
                      onPressed: isRowReady(row) ? onAdd : null,
                      child: Text(row.selected == null ? 'Choose a product' : (row.selected!.quantityInProductUnit == null ? 'Set quantity' : 'Add to cart')),
                    ),
            ),
        ]),
      ),
    );
  }

  String _priceLine(MatchCandidate c) {
    final p = c.product;
    final price = p.hasReliablePrice ? '${formatMoney(p.price)} / ${p.unit}' : 'Price needs confirmation';
    final qty = c.quantityInProductUnit;
    if (qty == null || !p.hasReliablePrice) return price;
    return '$price · ${formatQty(qty)} ${p.unit} ≈ ${formatMoney(p.price! * qty)}';
  }
}

class EditItemDialog extends StatefulWidget {
  const EditItemDialog({super.key, required this.item});

  final ExtractedItem item;

  @override
  State<EditItemDialog> createState() => _EditItemDialogState();
}

class _EditItemDialogState extends State<EditItemDialog> {
  late final _name = TextEditingController(text: widget.item.name);
  late final _qty = TextEditingController(text: widget.item.quantity == null ? '' : formatQty(widget.item.quantity!));
  late String? _unit = widget.item.unit;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    super.dispose();
  }

  void _save() {
    final q = num.tryParse(_qty.text.trim());
    if (_name.text.trim().isEmpty || q == null || q <= 0 || q > 1000) {
      setState(() => _error = 'Enter a product name and a quantity between 0 and 1000');
      return;
    }
    Navigator.pop(context, ExtractedItem(name: _name.text.trim(), quantity: q, unit: _unit, brand: widget.item.brand));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit item'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('edit-name'), controller: _name, decoration: const InputDecoration(labelText: 'Product')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              key: const Key('edit-qty'),
              controller: _qty,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Quantity'),
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<String?>(
            key: const Key('edit-unit'),
            value: _unit,
            hint: const Text('unit'),
            items: [for (final u in kUnits) DropdownMenuItem(value: u, child: Text(u))],
            onChanged: (u) => setState(() => _unit = u),
          ),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(key: const Key('edit-save'), onPressed: _save, child: const Text('Update')),
      ],
    );
  }
}
