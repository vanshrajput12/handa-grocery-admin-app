import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';

/// Store settings, saved in Firestore at `settings/store`.
///
/// Fields: storeName, phone, address, acceptingOrders, deliveryFee,
/// freeDeliveryAbove, minOrder, codEnabled, orderAlerts.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _ref = FirebaseFirestore.instance.collection('settings').doc('store');
  final _formKey = GlobalKey<FormState>();

  final _storeName = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _deliveryFee = TextEditingController();
  final _freeAbove = TextEditingController();
  final _minOrder = TextEditingController();

  bool _acceptingOrders = true;
  bool _cod = true;
  bool _alerts = true;

  /// Values as last loaded / saved, used to know if anything changed.
  Map<String, dynamic> _saved = {};

  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  List<TextEditingController> get _controllers =>
      [_storeName, _phone, _address, _deliveryFee, _freeAbove, _minOrder];

  @override
  void initState() {
    super.initState();
    for (final c in _controllers) {
      c.addListener(_refresh);
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  // ───────────── Load / save ─────────────

  Map<String, dynamic> _values() => {
    'storeName': _storeName.text.trim(),
    'phone': _phone.text.trim(),
    'address': _address.text.trim(),
    'acceptingOrders': _acceptingOrders,
    'deliveryFee': num.tryParse(_deliveryFee.text.trim()) ?? 0,
    'freeDeliveryAbove': num.tryParse(_freeAbove.text.trim()) ?? 0,
    'minOrder': num.tryParse(_minOrder.text.trim()) ?? 0,
    'codEnabled': _cod,
    'orderAlerts': _alerts,
  };

  bool get _dirty => !mapEquals(_values(), _saved);

  String _numText(dynamic v, num fallback) {
    final n = v is num ? v : fallback;
    return n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final snap = await _ref.get();
      final d = snap.data() ?? <String, dynamic>{};

      _storeName.text = (d['storeName'] ?? 'Handa Grocery').toString();
      _phone.text = (d['phone'] ?? '').toString();
      _address.text = (d['address'] ?? '').toString();
      _deliveryFee.text = _numText(d['deliveryFee'], 30);
      _freeAbove.text = _numText(d['freeDeliveryAbove'], 500);
      _minOrder.text = _numText(d['minOrder'], 100);
      _acceptingOrders = d['acceptingOrders'] as bool? ?? true;
      _cod = d['codEnabled'] as bool? ?? true;
      _alerts = d['orderAlerts'] as bool? ?? true;

      _saved = _values();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _friendly(e);
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    final values = _values();
    try {
      await _ref.set(
        {...values, 'updatedAt': FieldValue.serverTimestamp()},
        SetOptions(merge: true),
      );
      _saved = values;
      if (mounted) _toast('Settings saved');
    } catch (e) {
      if (mounted) _toast(_friendly(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _friendly(Object e) {
    if (e is FirebaseException) {
      if (e.code == 'permission-denied') {
        return 'Permission denied. Add a Firestore rule for settings/store.';
      }
      if (e.code == 'unavailable') {
        return 'Cannot reach Firestore. Check your internet connection.';
      }
    }
    return 'Something went wrong. Please try again.';
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: error ? AppColors.error : AppColors.deepGreen,
        ),
      );
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          'You will need to sign in again to manage the store.',
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.mutedText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(100, 42),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {
      if (mounted) _toast('Could not sign out. Please try again.', error: true);
    }
  }

  // ───────────── Validators ─────────────

  String? _required(String? v, String message) =>
      (v ?? '').trim().isEmpty ? message : null;

  String? _phoneCheck(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Enter the store phone number';
    if (!RegExp(r'^\+?[0-9 ]{10,14}$').hasMatch(t)) {
      return 'Enter a valid phone number';
    }
    return null;
  }

  String? _amount(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Enter an amount (0 for none)';
    if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(t)) return 'Numbers only';
    return null;
  }

  InputDecoration _dec(String label,
      {IconData? icon, String? hint, String? prefix}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        prefixText: prefix,
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        labelStyle: GoogleFonts.poppins(fontSize: 13),
        filled: true,
        fillColor: AppColors.background,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      );

  // ───────────── Build ─────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return _LoadError(message: _loadError!, onRetry: _load);
    }

    final email = FirebaseAuth.instance.currentUser?.email ?? 'Admin';
    final canSave = _dirty && !_saving;

    return Column(
      children: [
        Expanded(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              children: [
                _Header(open: _acceptingOrders),
                const SizedBox(height: 18),

                // ── Store profile ──
                _SectionCard(
                  icon: Icons.storefront_outlined,
                  title: 'Store profile',
                  children: [
                    TextFormField(
                      controller: _storeName,
                      textCapitalization: TextCapitalization.words,
                      decoration:
                      _dec('Store name', icon: Icons.store_mall_directory_outlined),
                      validator: (v) => _required(v, 'Enter the store name'),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: _dec('Phone number',
                          icon: Icons.phone_outlined, hint: 'e.g. 9876543210'),
                      validator: _phoneCheck,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _address,
                      minLines: 2,
                      maxLines: 3,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: _dec('Store address',
                          icon: Icons.location_on_outlined),
                      validator: (v) => _required(v, 'Enter the store address'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── Orders ──
                _SectionCard(
                  icon: Icons.shopping_bag_outlined,
                  title: 'Orders',
                  children: [
                    _SwitchRow(
                      title: 'Accepting orders',
                      subtitle: _acceptingOrders
                          ? 'Customers can place orders now'
                          : 'Store is closed in the customer app',
                      value: _acceptingOrders,
                      onChanged: (v) => setState(() => _acceptingOrders = v),
                    ),
                    const _SoftDivider(),
                    _SwitchRow(
                      title: 'Cash on delivery',
                      subtitle: 'Let customers pay when the order arrives',
                      value: _cod,
                      onChanged: (v) => setState(() => _cod = v),
                    ),
                    const _SoftDivider(),
                    _SwitchRow(
                      title: 'New order alerts',
                      subtitle: 'Get notified when an order is placed',
                      value: _alerts,
                      onChanged: (v) => setState(() => _alerts = v),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── Delivery ──
                _SectionCard(
                  icon: Icons.delivery_dining_outlined,
                  title: 'Delivery & pricing',
                  children: [
                    TextFormField(
                      controller: _deliveryFee,
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      decoration: _dec('Delivery fee',
                          icon: Icons.currency_rupee_rounded),
                      validator: _amount,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _freeAbove,
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      decoration: _dec('Free delivery above',
                          icon: Icons.local_offer_outlined,
                          hint: '0 = never free'),
                      validator: _amount,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _minOrder,
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      decoration: _dec('Minimum order amount',
                          icon: Icons.shopping_cart_outlined,
                          hint: '0 = no minimum'),
                      validator: _amount,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── Account ──
                _SectionCard(
                  icon: Icons.admin_panel_settings_outlined,
                  title: 'Account',
                  children: [
                    Row(
                      children: [
                        Container(
                          height: 44,
                          width: 44,
                          decoration: const BoxDecoration(
                            color: AppColors.softGreen,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.person_outline_rounded,
                              color: AppColors.green),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Signed in as',
                                style: GoogleFonts.poppins(
                                  fontSize: 11.5,
                                  color: AppColors.mutedText,
                                ),
                              ),
                              Text(
                                email,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.poppins(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.darkText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _signOut,
                        icon: const Icon(Icons.logout_rounded, size: 20),
                        label: const Text('Sign out'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),

        // ── Save bar ──
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: const Border(top: BorderSide(color: AppColors.border)),
            boxShadow: [
              BoxShadow(
                color: AppColors.deepGreen.withValues(alpha: 0.06),
                blurRadius: 14,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: canSave ? _save : null,
              child: _saving
                  ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Colors.white,
                ),
              )
                  : Text(_dirty ? 'Save changes' : 'All changes saved'),
            ),
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 20, 16, 20),
      decoration: BoxDecoration(
        gradient: AppColors.brandGradient,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.deepGreen.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Settings',
                  style: GoogleFonts.poppins(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Manage your store preferences',
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 8,
                  width: 8,
                  decoration: BoxDecoration(
                    color: open ? AppColors.orange : Colors.white54,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  open ? 'Open' : 'Closed',
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Section card ─────────────────────────

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.deepGreen.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                height: 36,
                width: 36,
                decoration: BoxDecoration(
                  color: AppColors.softGreen,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 19, color: AppColors.green),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: GoogleFonts.poppins(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.darkText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.poppins(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.darkText,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: GoogleFonts.poppins(
                  fontSize: 11.5,
                  height: 1.35,
                  color: AppColors.mutedText,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Switch(
          value: value,
          onChanged: onChanged,
          thumbColor: WidgetStateProperty.all(Colors.white),
          trackColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                ? AppColors.green
                : AppColors.border,
          ),
          trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        ),
      ],
    );
  }
}

class _SoftDivider extends StatelessWidget {
  const _SoftDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 12),
      child: Divider(height: 1, color: AppColors.border),
    );
  }
}

// ───────────────────────── Load error ─────────────────────────

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 76,
              width: 76,
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.error_outline_rounded,
                  size: 36, color: AppColors.error),
            ),
            const SizedBox(height: 16),
            Text(
              'Unable to load settings',
              style: GoogleFonts.poppins(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.darkText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 12.5,
                color: AppColors.mutedText,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 20),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}