import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaani_kirana/features/auth/screens/login_screen.dart';
import 'package:vaani_kirana/features/auth/screens/register_screen.dart';
import 'package:vaani_kirana/features/auth/screens/setup_screens.dart';
import 'package:vaani_kirana/features/customer/cart/cart_controller.dart';
import 'package:vaani_kirana/features/customer/checkout/checkout_review_screen.dart';
import 'package:vaani_kirana/features/customer/customer_providers.dart';
import 'package:vaani_kirana/features/customer/orders/order_history_screen.dart';
import 'package:vaani_kirana/features/customer/stores/store_selector.dart';
import 'package:vaani_kirana/features/customer/voice_ordering/voice_order_screen.dart';
import 'package:vaani_kirana/features/shopkeeper/order_management/shop_order_card.dart';
import 'package:vaani_kirana/features/shopkeeper/voice_commands/command_panel.dart';
import 'package:vaani_kirana/models/order.dart';

import 'fakes.dart';

void main() {
  testWidgets('login validates input before calling Supabase', (tester) async {
    await pumpWithFakes(tester, Fakes(), const LoginScreen());
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pump();
    expect(find.text('Enter a valid email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
  });

  testWidgets('registration offers customer and shopkeeper only (never admin)', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    await pumpWithFakes(tester, Fakes(), const RegisterScreen());
    expect(find.text('Customer'), findsOneWidget);
    expect(find.text('Shopkeeper'), findsOneWidget);
    expect(find.text('Admin'), findsNothing);
    await tester.tap(find.byKey(const Key('register-submit')));
    await tester.pump();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
  });

  testWidgets('missing Supabase config shows setup screen, not a fake login', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigMissingScreen(missing: ['SUPABASE_URL'])));
    expect(find.text('Vaani Kirana needs configuration'), findsOneWidget);
    expect(find.text('SUPABASE_URL'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('customer selects multiple stores', (tester) async {
    final c = await pumpWithFakes(tester, Fakes(), const SingleChildScrollView(child: StoreSelector()));
    await tester.tap(find.text('Sri Lakshmi Kirana'));
    await tester.tap(find.text('Sai General Store'));
    await tester.pump();
    expect(c.read(selectedStoresProvider), {storeA, storeB});
    await tester.tap(find.text('Sai General Store'));
    await tester.pump();
    expect(c.read(selectedStoresProvider), {storeA});
  });

  testWidgets('voice order: edit transcript, resolve ambiguity, edit quantity, add to cart', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final fakes = Fakes();
    final c = ProviderContainer(overrides: fakes.overrides, retry: (_, _) => null);
    addTearDown(c.dispose);
    c.read(selectedStoresProvider.notifier).toggle(storeA);
    c.read(selectedStoresProvider.notifier).toggle(storeB);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: VoiceOrderScreen()))));

    // Transcribed text (e.g. from Wispr Flow) is editable before submitting.
    await tester.enterText(find.byKey(const Key('voice-input')), 'నాకు ఒక కిలో బియ్యం');
    await tester.enterText(find.byKey(const Key('voice-input')), 'నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు');
    await tester.tap(find.byKey(const Key('submit-voice')));
    await tester.pumpAndSettle();
    expect(fakes.catalog.calls.single, 'parse:నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు');
    expect(find.text('rice — 1 kg'), findsOneWidget);
    expect(find.text('Choose a product'), findsOneWidget); // ambiguous rice not yet addable

    await tester.tap(find.byKey(const Key('candidate-sai-rice')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('add-item')).first);
    await tester.pump();
    expect(c.read(cartProvider)[storeB]!.lines.single.product.id, 'sai-rice');

    // Edit milk quantity -> re-matched by the backend.
    await tester.tap(find.byKey(const Key('edit-item')).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('edit-qty')), '3');
    await tester.tap(find.byKey(const Key('edit-save')));
    await tester.pumpAndSettle();
    expect(fakes.catalog.calls.last, 'match:milk:3');
    expect(find.text('milk — 3 litre'), findsOneWidget);
  });

  testWidgets('voice order requires a selected store', (tester) async {
    await pumpWithFakes(tester, Fakes(), const VoiceOrderScreen());
    expect(find.text('Select at least one store before ordering by voice.'), findsOneWidget);
  });

  testWidgets('checkout review needs explicit acknowledgement and confirmation', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final fakes = Fakes();
    final c = ProviderContainer(overrides: fakes.overrides, retry: (_, _) => null);
    addTearDown(c.dispose);
    c.read(cartProvider.notifier).add(rice, 'Sri Lakshmi Kirana', 1);
    c.read(cartProvider.notifier).add(milk, 'Sai General Store', 1);
    await pumpWithFakes(tester, fakes, const CheckoutReviewScreen(), container: c);

    expect(find.text('Sri Lakshmi Kirana'), findsOneWidget);
    expect(find.text('Sai General Store'), findsOneWidget);
    expect(find.text('Price TBC'), findsOneWidget);
    expect(find.textContaining('price will be confirmed'), findsOneWidget);
    final place = find.byKey(const Key('place-order'));
    expect(tester.widget<FilledButton>(place).onPressed, isNull);

    await tester.tap(find.byKey(const Key('ack-checkbox')));
    await tester.pump();
    await tester.tap(place);
    await tester.pumpAndSettle();
    expect(find.text('Place 2 order(s)?'), findsOneWidget);
    expect(fakes.orders.confirmCalls, isEmpty); // nothing until the dialog is confirmed
    await tester.tap(find.text('Place order'));
    await tester.pumpAndSettle();
    expect(fakes.orders.confirmCalls.single['total'], '90.00');
    expect(fakes.orders.confirmCalls.single['stores'], unorderedEquals([storeA, storeB]));
    expect(c.read(cartProvider), isEmpty);
    expect(find.text('route:/customer/orders'), findsOneWidget);
  });

  testWidgets('order history shows independent store order statuses', (tester) async {
    final fakes = Fakes();
    fakes.orders.sessions = [
      CheckoutSession(id: 's1', aggregateStatus: 'PARTIALLY_REJECTED', total: 120, createdAt: DateTime(2026, 11, 30), orders: [
        Order(id: 'order-aaaa-1', checkoutSessionId: 's1', storeId: storeA, storeName: 'Sri Lakshmi Kirana', status: OrderStatus.ACCEPTED, subtotal: 60, createdAt: DateTime(2026, 11, 30)),
        Order(id: 'order-bbbb-2', checkoutSessionId: 's1', storeId: storeB, storeName: 'Sai General Store', status: OrderStatus.REJECTED, subtotal: 60, createdAt: DateTime(2026, 11, 30)),
      ]),
    ];
    await pumpWithFakes(tester, fakes, const OrderHistoryScreen());
    expect(find.text('Some stores rejected'), findsOneWidget);
    expect(find.text('Accepted'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
  });

  testWidgets('shopkeeper order card offers only valid next statuses', (tester) async {
    final fakes = Fakes();
    final order = Order(id: 'order-1234-5678', checkoutSessionId: 's', storeId: storeA, status: OrderStatus.PLACED, subtotal: 60, createdAt: DateTime(2026));
    var changed = 0;
    await pumpWithFakes(tester, fakes, ShopOrderCard(order: order, onChanged: () => changed++));
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
    expect(find.text('Complete'), findsNothing);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(fakes.orders.statusCalls, ['order-1234-5678:ACCEPTED']);
    expect(changed, 1);

    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Reject this order?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fakes.orders.statusCalls.length, 1);
  });

  testWidgets('shopkeeper command shows proposal and executes only after confirmation', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    final fakes = Fakes();
    var refreshed = 0;
    await pumpWithFakes(tester, fakes, CommandPanel(storeId: storeA, onCatalogChanged: () => refreshed++));
    await tester.enterText(find.byKey(const Key('voice-input')), 'Change atta price from 80 to 100 rupees');
    await tester.tap(find.byKey(const Key('submit-voice')));
    await tester.pumpAndSettle();
    expect(find.text('Change price of Aashirvaad Atta from ₹80 to ₹100 per kg'), findsOneWidget);
    expect(fakes.catalog.confirmed, isEmpty);
    await tester.tap(find.byKey(const Key('proposal-confirm')));
    await tester.pumpAndSettle();
    expect(fakes.catalog.confirmed, ['op-1']);
    expect(refreshed, 1);
  });
}
