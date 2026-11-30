import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/product.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/status_chip.dart';
import '../cart/cart_controller.dart';
import '../customer_providers.dart';

/// Manual product browsing for one store (mock catalog data).
class StoreCatalogScreen extends ConsumerStatefulWidget {
  const StoreCatalogScreen({super.key, required this.storeId});

  final String storeId;

  @override
  ConsumerState<StoreCatalogScreen> createState() => _StoreCatalogScreenState();
}

class _StoreCatalogScreenState extends ConsumerState<StoreCatalogScreen> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(storeCatalogProvider(widget.storeId));
    final stores = ref.watch(storesProvider).value ?? const [];
    final storeName = stores.where((s) => s.id == widget.storeId).map((s) => s.name).firstOrNull ?? 'Store';
    return ResponsiveBody(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(storeName, style: Theme.of(context).textTheme.titleLarge),
            const Text('Sample catalog prices — final prices are confirmed by the shop.', style: TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search products (e.g. rice, పాలు)'),
              onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
            ),
          ]),
        ),
        Expanded(
          child: AsyncView(
            value: catalog,
            onRetry: () => ref.invalidate(storeCatalogProvider(widget.storeId)),
            isEmpty: (l) => l.isEmpty,
            builder: (products) {
              final visible = products.where((p) => _filter.isEmpty || p.displayName.toLowerCase().contains(_filter) || p.category.toLowerCase().contains(_filter)).toList();
              if (visible.isEmpty) return const MessageView(icon: Icons.search_off, message: 'No products match your search.');
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: visible.length,
                itemBuilder: (_, i) => ProductTile(product: visible[i], storeName: storeName),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class ProductTile extends ConsumerWidget {
  const ProductTile({super.key, required this.product, required this.storeName});

  final Product product;
  final String storeName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = product;
    final unavailable = p.availability == 'out_of_stock';
    return Card(
      child: ListTile(
        title: Text(p.displayName),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${p.category} · ${p.hasReliablePrice ? '${formatMoney(p.price)} / ${p.unit}' : 'Price needs shopkeeper confirmation'}'),
          if (p.availability == 'uncertain') const WarningText('Availability needs shopkeeper confirmation'),
          if (unavailable) const WarningText('Out of stock'),
        ]),
        trailing: IconButton.filledTonal(
          tooltip: 'Add to cart',
          icon: const Icon(Icons.add_shopping_cart),
          onPressed: unavailable
              ? null
              : () async {
                  final qty = await askQuantity(context, p);
                  if (qty == null) return;
                  ref.read(cartProvider.notifier).add(p, storeName, qty);
                  if (context.mounted) showFeedback(context, 'Added ${formatQty(qty)} ${p.unit} ${p.name}');
                },
        ),
      ),
    );
  }
}

Future<num?> askQuantity(BuildContext context, Product p, {num initial = 1}) =>
    showDialog<num>(context: context, builder: (_) => _QuantityDialog(product: p, initial: initial));

class _QuantityDialog extends StatefulWidget {
  const _QuantityDialog({required this.product, required this.initial});

  final Product product;
  final num initial;

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  late final _controller = TextEditingController(text: formatQty(widget.initial));
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final v = num.tryParse(_controller.text);
    if (v == null || v <= 0 || v > 1000) {
      setState(() => _error = 'Enter a quantity between 0 and 1000');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('How much ${widget.product.name}?'),
      content: TextField(
        key: const Key('qty-field'),
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
        decoration: InputDecoration(suffixText: widget.product.unit, labelText: 'Quantity', errorText: _error),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(key: const Key('qty-submit'), onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}
