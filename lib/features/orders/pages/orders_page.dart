import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

// Adjust this path to where app_theme.dart lives in your admin project.
import '../../../core/theme/app_theme.dart';
import '../../../services/order_service.dart';
import '../cubit/orders_cubit.dart';

class OrdersPage extends StatelessWidget {
  const OrdersPage({super.key});

  static const statuses = [
    'Order Placed',
    'Confirmed',
    'Preparing',
    'Ready for Pickup',
    'Out for Delivery',
    'Delivered',
    'Cancelled',
  ];

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OrdersCubit, OrdersState>(
      builder: (context, state) {
        if (state is OrdersLoading) {
          return const Center(child: CircularProgressIndicator());
        }

        if (state is OrdersError) {
          return _CenterMessage(
            icon: Icons.error_outline_rounded,
            title: 'Unable to load orders',
            subtitle: state.message,
            color: AppColors.error,
          );
        }

        if (state is! OrdersLoaded) {
          return const SizedBox.shrink();
        }

        if (state.orders.isEmpty) {
          return const _CenterMessage(
            icon: Icons.receipt_long_outlined,
            title: 'No orders yet',
            subtitle: 'New customer orders will show up here.',
            color: AppColors.green,
          );
        }

        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Header(total: state.orders.length),
              const SizedBox(height: 20),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: state.orders.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final order = state.orders[index];
                    return _OrderCard(
                      key: ValueKey(order['orderId']),
                      order: order,
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ───────────────────────── Helpers ─────────────────────────

String _money(dynamic value) {
  num? number;

  if (value is num) {
    number = value;
  } else {
    number = num.tryParse(value?.toString() ?? '');
  }

  if (number == null) return '₹0';

  if (number == number.roundToDouble()) {
    return '₹${number.toInt()}';
  }

  return '₹${number.toStringAsFixed(2)}';
}

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.total});
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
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
                  'Orders',
                  style: GoogleFonts.poppins(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Track and update customer orders',
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.orange,
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.receipt_long_rounded,
                    color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Text(
                  '$total total',
                  style: GoogleFonts.poppins(
                    fontSize: 13,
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

// ───────────────────────── Order card ─────────────────────────

class _OrderCard extends StatelessWidget {
  const _OrderCard({super.key, required this.order});
  final Map<String, dynamic> order;

  Future<void> _changeStatus(
      BuildContext context,
      String? status,
      String current,
      ) async {
    if (status == null || status == current) return;

    final cubit = context.read<OrdersCubit>();
    final messenger = ScaffoldMessenger.of(context);

    Map<String, String>? partner;

    if (status == OrderFlow.cancelled) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => const _ConfirmCancelDialog(),
      );

      if (confirmed != true) return;
    } else if (status == OrderFlow.outForDelivery) {
      partner = await showDialog<Map<String, String>>(
        context: context,
        builder: (_) => const _DeliveryPartnerDialog(),
      );

      // Dialog dismissed: do not change the status.
      if (partner == null) return;
    }

    final String? error = await cubit.updateStatus(
      order,
      status,
      deliveryPartner: partner,
    );

    if (error != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(error),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rawAddress = order['deliveryAddress'];
    final addr = rawAddress is Map
        ? Map<String, dynamic>.from(rawAddress)
        : <String, dynamic>{};

    final customer =
    (addr['name'] ?? order['userEmail'] ?? 'Customer').toString();
    final phone = (addr['phone'] ?? '').toString();
    final fullAddress = [
      addr['address'],
      addr['city'],
      addr['state'],
      addr['pincode'],
    ].where((p) => p != null && p.toString().trim().isNotEmpty).join(', ');

    final rawItems = order['items'];
    final items = rawItems is List
        ? rawItems
        .whereType<Map>()
        .map((i) => '${i['productName']} × ${i['quantity']}')
        .toList()
        : <String>[];

    final orderId = (order['orderId'] ?? '').toString();
    final method = (order['paymentMethod'] ?? '').toString();
    final payStatus = (order['paymentStatus'] ?? '').toString();
    final currentStatus = (order['orderStatus'] ?? 'Order Placed').toString();

    // Items + delivery line (only for orders saved with a delivery charge)
    String chargesText = '';
    if (order.containsKey('deliveryCharge')) {
      final dynamic fee = order['deliveryCharge'];
      final bool free = fee is num ? fee == 0 : true;

      chargesText =
      'Items ${_money(order['itemsTotal'])}  •  Delivery ${free ? 'FREE' : _money(fee)}';
    }

    // Delivery partner (only if admin saved one)
    final rawPartner = order['deliveryPartner'];
    final partnerMap = rawPartner is Map
        ? Map<String, dynamic>.from(rawPartner)
        : <String, dynamic>{};
    final partnerText = [partnerMap['name'], partnerMap['phone']]
        .where((p) => p != null && p.toString().trim().isNotEmpty)
        .join('  •  ');

    final bool cancelledByCustomer =
        currentStatus == OrderFlow.cancelled && order['cancelledBy'] == 'customer';

    // Only forward steps (and Cancel) are offered; final statuses are locked.
    final List<String> allowed = OrderFlow.allowedNext(currentStatus);
    final bool locked = allowed.isEmpty;
    final List<String> options = [currentStatus, ...allowed];

    final statusColor = AppColors.statusColor(currentStatus);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.deepGreen.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // colored accent strip based on status
              Container(width: 5, color: statusColor),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // top row: id + status chip + total
                      Row(
                        children: [
                          Container(
                            height: 42,
                            width: 42,
                            decoration: const BoxDecoration(
                              color: AppColors.softGreen,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.shopping_bag_outlined,
                              color: AppColors.green,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Order #$orderId',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.poppins(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.darkText,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                StatusChip(currentStatus),
                              ],
                            ),
                          ),
                          Text(
                            _money(order['totalAmount']),
                            style: GoogleFonts.poppins(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: AppColors.green,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(),
                      const SizedBox(height: 14),

                      _InfoRow(
                        icon: Icons.person_outline_rounded,
                        text: phone.isEmpty ? customer : '$customer  •  $phone',
                      ),
                      _InfoRow(
                        icon: Icons.location_on_outlined,
                        text: fullAddress.isEmpty
                            ? 'Address not available'
                            : fullAddress,
                      ),
                      _InfoRow(
                        icon: Icons.payments_outlined,
                        text: payStatus.isEmpty
                            ? method
                            : '$method  •  $payStatus',
                      ),
                      _InfoRow(
                        icon: Icons.local_shipping_outlined,
                        text: chargesText,
                      ),
                      _InfoRow(
                        icon: Icons.delivery_dining_rounded,
                        text: partnerText.isEmpty
                            ? ''
                            : 'Delivery partner: $partnerText',
                      ),
                      _InfoRow(
                        icon: Icons.info_outline_rounded,
                        text: cancelledByCustomer ? 'Cancelled by customer' : '',
                      ),

                      if (items.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: items
                              .map(
                                (t) => Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(16),
                                border:
                                Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                t,
                                style: GoogleFonts.poppins(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.darkText,
                                ),
                              ),
                            ),
                          )
                              .toList(),
                        ),
                      ],

                      const SizedBox(height: 16),

                      // status dropdown
                      Row(
                        children: [
                          Text(
                            'Update status',
                            style: GoogleFonts.poppins(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.mutedText,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Container(
                              padding:
                              const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: AppColors.softGreen,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: currentStatus,
                                  borderRadius: BorderRadius.circular(14),
                                  dropdownColor: Colors.white,
                                  icon: Icon(
                                    locked
                                        ? Icons.lock_outline_rounded
                                        : Icons.keyboard_arrow_down_rounded,
                                    color: AppColors.deepGreen,
                                  ),
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.deepGreen,
                                  ),
                                  items: options.map((status) {
                                    return DropdownMenuItem(
                                      value: status,
                                      child: Row(
                                        children: [
                                          Container(
                                            height: 8,
                                            width: 8,
                                            decoration: BoxDecoration(
                                              color: AppColors.statusColor(
                                                  status),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Text(status),
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: locked
                                      ? null
                                      : (status) => _changeStatus(
                                    context,
                                    status,
                                    currentStatus,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (locked) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Final status. This order can no longer be changed.',
                          style: GoogleFonts.poppins(
                            fontSize: 11,
                            color: AppColors.mutedText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.green),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.poppins(
                fontSize: 13,
                height: 1.4,
                color: AppColors.darkText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Dialogs ─────────────────────────

class _ConfirmCancelDialog extends StatelessWidget {
  const _ConfirmCancelDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Cancel this order?',
        style: GoogleFonts.poppins(
          fontWeight: FontWeight.w700,
          color: AppColors.darkText,
        ),
      ),
      content: Text(
        'The customer will see this order as cancelled. '
            'This cannot be undone.',
        style: GoogleFonts.poppins(fontSize: 13, color: AppColors.mutedText),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            'Keep order',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.green,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.orange,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Cancel order',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _DeliveryPartnerDialog extends StatefulWidget {
  const _DeliveryPartnerDialog();

  @override
  State<_DeliveryPartnerDialog> createState() => _DeliveryPartnerDialogState();
}

class _DeliveryPartnerDialogState extends State<_DeliveryPartnerDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    Navigator.pop(context, <String, String>{
      'name': _name.text.trim(),
      'phone': _phone.text.trim(),
    });
  }

  InputDecoration _decoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, color: AppColors.green, size: 20),
      counterText: '',
      filled: true,
      fillColor: AppColors.background,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.green, width: 1.4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Delivery partner',
        style: GoogleFonts.poppins(
          fontWeight: FontWeight.w700,
          color: AppColors.darkText,
        ),
      ),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: _decoration('Partner name', Icons.person_outline),
                validator: (value) {
                  if (value == null || value.trim().length < 2) {
                    return 'Enter the partner name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration:
                _decoration('Phone (optional)', Icons.phone_outlined),
                validator: (value) {
                  final String text = value?.trim() ?? '';
                  if (text.isEmpty) return null;
                  if (!RegExp(r'^[6-9]\d{9}$').hasMatch(text)) {
                    return 'Enter a valid 10-digit number';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.green,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.green,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Out for delivery',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Empty / error state ─────────────────────────

class _CenterMessage extends StatelessWidget {
  const _CenterMessage({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 76,
              width: 76,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 36, color: color),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: GoogleFonts.poppins(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.darkText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 13,
                color: AppColors.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}