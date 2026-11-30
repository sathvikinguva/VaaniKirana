import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/providers/auth_controller.dart';
import 'cart/cart_controller.dart';

/// Bottom navigation for the customer experience.
class CustomerShell extends ConsumerWidget {
  const CustomerShell({super.key, required this.child, required this.location});

  final Widget child;
  final String location;

  static const _tabs = ['/customer', '/customer/voice', '/customer/cart', '/customer/orders'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final count = cart.values.fold<int>(0, (n, s) => n + s.lines.length);
    var index = _tabs.lastIndexWhere((t) => location.startsWith(t));
    if (index < 0) index = 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vaani Kirana'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
          ),
        ],
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => context.go(_tabs[i]),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          const NavigationDestination(icon: Icon(Icons.mic_none), label: 'Voice order'),
          NavigationDestination(icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(Icons.shopping_cart_outlined)), label: 'Cart'),
          const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Orders'),
        ],
      ),
    );
  }
}
