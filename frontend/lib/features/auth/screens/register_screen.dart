import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/store.dart';
import '../widgets/auth_card.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  UserRole _role = UserRole.customer;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final signedIn = await ref.read(authRepositoryProvider).register(
            email: _email.text.trim(),
            password: _password.text,
            fullName: _name.text.trim(),
            phone: _phone.text.trim(),
            role: _role,
          );
      if (!signedIn && mounted) {
        setState(() => _info = 'Account created. Check your email to confirm it, then log in.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ResponsiveBody(
        maxWidth: 480,
        child: AuthCard(
          title: 'Create your account',
          subtitle: 'Shopkeepers get store access only after an administrator approves their request.',
          child: Form(
            key: _form,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<UserRole>(
                key: const Key('role-select'),
                segments: const [
                  ButtonSegment(value: UserRole.customer, icon: Icon(Icons.shopping_basket), label: Text('Customer')),
                  ButtonSegment(value: UserRole.shopkeeper, icon: Icon(Icons.store), label: Text('Shopkeeper')),
                ],
                selected: {_role},
                onSelectionChanged: (s) => setState(() => _role = s.first),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('register-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: 'Full name'),
                validator: (v) => (v == null || v.trim().length < 2) ? 'Enter your name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('register-phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone (optional)'),
                validator: (v) => (v == null || v.isEmpty || RegExp(r'^[0-9+ -]{6,20}$').hasMatch(v)) ? null : 'Enter a valid phone number',
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('register-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
                validator: validateEmail,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('register-password'),
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password (min 8 characters)'),
                validator: (v) => (v == null || v.length < 8) ? 'Use at least 8 characters' : null,
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              if (_info != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_info!)),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('register-submit'),
                onPressed: _busy ? null : _submit,
                child: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Create account'),
              ),
              TextButton(onPressed: () => context.go('/login'), child: const Text('Already registered? Log in')),
            ]),
          ),
        ),
      ),
    );
  }
}
