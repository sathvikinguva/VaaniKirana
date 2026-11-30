import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/membership_review_screen.dart';
import '../../features/auth/providers/auth_controller.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/auth/screens/reset_password_screen.dart';
import '../../features/auth/screens/setup_screens.dart';
import '../../features/customer/cart/cart_screen.dart';
import '../../features/customer/checkout/checkout_review_screen.dart';
import '../../features/customer/customer_shell.dart';
import '../../features/customer/dashboard/customer_dashboard.dart';
import '../../features/customer/orders/order_history_screen.dart';
import '../../features/customer/stores/store_catalog_screen.dart';
import '../../features/customer/voice_ordering/voice_order_screen.dart';
import '../../features/shopkeeper/dashboard/shopkeeper_dashboard.dart';
import '../../models/store.dart';

const _publicRoutes = {'/login', '/register', '/reset-password'};

String homeFor(UserRole role) => switch (role) {
      UserRole.customer => '/customer',
      UserRole.shopkeeper => '/shop',
      UserRole.admin => '/admin',
    };

/// Pure redirect logic: role comes from the backend profile, so changing anything
/// client-side cannot unlock another experience (the API enforces it too).
String? authRedirect(AuthSession session, String location) {
  switch (session.status) {
    case AuthStatus.loading:
      return location == '/splash' ? null : '/splash';
    case AuthStatus.profileError:
      return location == '/profile-error' ? null : '/profile-error';
    case AuthStatus.signedOut:
      return _publicRoutes.contains(location) ? null : '/login';
    case AuthStatus.signedIn:
      final home = homeFor(session.profile!.role);
      if (location.startsWith(home)) return null;
      return home;
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier(0);
  ref.listen(authControllerProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) => authRedirect(ref.read(authControllerProvider), state.matchedLocation),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/profile-error', builder: (_, _) => const ProfileErrorScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: '/reset-password', builder: (_, _) => const ResetPasswordScreen()),
      ShellRoute(
        builder: (_, state, child) => CustomerShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/customer', builder: (_, _) => const CustomerDashboard()),
          GoRoute(path: '/customer/voice', builder: (_, _) => const VoiceOrderScreen()),
          GoRoute(path: '/customer/cart', builder: (_, _) => const CartScreen()),
          GoRoute(path: '/customer/checkout', builder: (_, _) => const CheckoutReviewScreen()),
          GoRoute(path: '/customer/orders', builder: (_, _) => const OrderHistoryScreen()),
          GoRoute(path: '/customer/store/:id', builder: (_, s) => StoreCatalogScreen(storeId: s.pathParameters['id']!)),
        ],
      ),
      GoRoute(path: '/shop', builder: (_, _) => const ShopkeeperHome()),
      GoRoute(path: '/admin', builder: (_, _) => const MembershipReviewScreen()),
    ],
  );
});
