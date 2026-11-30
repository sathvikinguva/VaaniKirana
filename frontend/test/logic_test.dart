import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaani_kirana/core/routing/app_router.dart';
import 'package:vaani_kirana/core/utils/formatters.dart';
import 'package:vaani_kirana/features/auth/providers/auth_controller.dart';
import 'package:vaani_kirana/features/customer/cart/cart_controller.dart';
import 'package:vaani_kirana/models/order.dart';
import 'package:vaani_kirana/models/store.dart';

import 'fakes.dart';

AuthSession signedIn(UserRole role) => AuthSession(AuthStatus.signedIn, profile: Profile(id: 'u', role: role));

void main() {
  group('role-aware navigation', () {
    test('signed-out users only reach public routes', () {
      const out = AuthSession(AuthStatus.signedOut);
      expect(authRedirect(out, '/customer'), '/login');
      expect(authRedirect(out, '/shop'), '/login');
      expect(authRedirect(out, '/register'), isNull);
      expect(authRedirect(out, '/reset-password'), isNull);
    });

    test('each role is confined to its own experience', () {
      expect(authRedirect(signedIn(UserRole.customer), '/shop'), '/customer');
      expect(authRedirect(signedIn(UserRole.customer), '/admin'), '/customer');
      expect(authRedirect(signedIn(UserRole.customer), '/customer/cart'), isNull);
      expect(authRedirect(signedIn(UserRole.shopkeeper), '/customer'), '/shop');
      expect(authRedirect(signedIn(UserRole.shopkeeper), '/login'), '/shop');
      expect(authRedirect(signedIn(UserRole.admin), '/shop'), '/admin');
    });

    test('loading and profile errors route to holding screens', () {
      expect(authRedirect(const AuthSession(AuthStatus.loading), '/customer'), '/splash');
      expect(authRedirect(const AuthSession(AuthStatus.profileError), '/customer'), '/profile-error');
    });
  });

  group('multi-store cart', () {
    late ProviderContainer container;
    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    test('groups lines per store and merges repeated products', () {
      final cart = container.read(cartProvider.notifier);
      cart.add(rice, 'Sri Lakshmi Kirana', 1);
      cart.add(milk, 'Sai General Store', 2);
      cart.add(rice, 'Sri Lakshmi Kirana', 0.5);
      final state = container.read(cartProvider);
      expect(state.keys, unorderedEquals([storeA, storeB]));
      expect(state[storeA]!.lines.single.quantity, 1.5);
      expect(state[storeA]!.estimatedSubtotal, 90);
      expect(state[storeB]!.estimatedSubtotal, 60);
      final input = cart.toCheckoutInput();
      expect(input[storeB]!.single.toJson(), {'product_id': 'sai-milk', 'quantity': 2, 'unit': 'litre'});
    });

    test('uncertain prices are excluded from estimates and flagged', () {
      final cart = container.read(cartProvider.notifier);
      cart.add(tomato, 'Sai General Store', 1);
      final s = container.read(cartProvider)[storeB]!;
      expect(s.estimatedSubtotal, 0);
      expect(s.hasUncertain, isTrue);
    });

    test('removing the last line removes the store group; zero quantity removes', () {
      final cart = container.read(cartProvider.notifier);
      cart.add(rice, 'A', 1);
      cart.add(milk, 'B', 1);
      cart.setQuantity(storeB, 'sai-milk', 0);
      expect(container.read(cartProvider).keys, [storeA]);
      cart.remove(storeA, 'slk-rice');
      expect(container.read(cartProvider), isEmpty);
    });
  });

  test('order lifecycle mirrors the backend', () {
    expect(kNextStatuses[OrderStatus.PLACED], [OrderStatus.ACCEPTED, OrderStatus.REJECTED]);
    expect(kNextStatuses[OrderStatus.READY], [OrderStatus.COMPLETED]);
    expect(kNextStatuses[OrderStatus.COMPLETED], isEmpty);
    expect(kNextStatuses[OrderStatus.REJECTED], isEmpty);
  });

  test('formatters', () {
    expect(formatQty(2), '2');
    expect(formatQty(0.5), '0.5');
    expect(formatMoney(null), 'Price TBC');
    expect(parseNum('60.00'), 60);
  });
}
