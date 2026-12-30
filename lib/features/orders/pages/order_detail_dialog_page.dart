import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../cubit/orders_cubit.dart';

// Darker orange for text on white (AppColors.orange is for fills).
const Color _orangeDark = Color(0xFFC25E00);

/// Full details of one order. It follows the live order list, so a status
/// change made while it is open shows up immediately.
class OrderDetailsDialog extends StatelessWidget {
  const OrderDetailsDialog({
    super.key,
    required this.orderId,
    required this.fallback,
  });

  final String orderId;

  /// The order as it was when the dialog opened (used until live data arrives).
  final Map<String, dynamic> fallback;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OrdersCubit, OrdersState>(
      builder: (context, state) {
        Map<String, dynamic> order = fallback;

        if (state is OrdersLoaded) {
          for (final o in state.orders) {
            if (o['orderId']?.toString() == orderId) {
              order = o;
              break;
            }
          }
        }

        return _DetailsView(order: order);
      },
    );
  }
}

// ───────────────────────── Helpers ─────────────────────────

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<Map<String, dynamic>> _items(dynamic value) {
  if (value is! List) return <Map<String, dynamic>>[];

  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

double _num(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

String _money(double value) {
  if (value == value.roundToDouble()) return '₹${value.toInt()}';
  return '₹${value.toStringAsFixed(2)}';
}

DateTime? _time(dynamic value) => value is Timestamp ? value.toDate() : null;

String _format(DateTime? date) {
  if (date == null) return 'Just now';

  const List<String> months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final int hour = date.hour > 12
      ? date.hour - 12
      : date.hour == 0
      ? 12
      : date.hour;
  final String minute = date.minute.toString().padLeft(2, '0');
  final String period = date.hour >= 12 ? 'PM' : 'AM';

  return '${date.day} ${months[date.month - 1]} ${date.year}, '
      '$hour:$minute $period';
}

class _Event {
  const _Event(this.status, this.label, this.time);

  final String status;
  final String label;
  final DateTime? time;
}

// ───────────────────────── Dialog body ─────────────────────────

class _DetailsView extends StatelessWidget {
  const _DetailsView({required this.order});

  final Map<String, dynamic> order;

  @override
  Widget build(BuildContext context) {
    final String orderId = (order['orderId'] ?? '').toString();
    final String status = (order['orderStatus'] ?? 'Order Placed').toString();

    final Map<String, dynamic> address = _map(order['deliveryAddress']);
    final Map<String, dynamic> times = _map(order['statusTimes']);
    final Map<String, dynamic> partner = _map(order['deliveryPartner']);
    final List<Map<String, dynamic>> items = _items(order['items']);

    // Money. Older orders have no itemsTotal, so it is added up from the items.
    final double itemsSum = items.fold<double>(
      0,
      (sum, item) => sum + _num(item['totalPrice']),
    );
    final double itemsTotal = order['itemsTotal'] != null
        ? _num(order['itemsTotal'])
        : itemsSum;
    final bool hasDelivery = order.containsKey('deliveryCharge');
    final double delivery = _num(order['deliveryCharge']);
    final double total = _num(order['totalAmount']);

    // Customer
    final String name = (address['name'] ?? order['userEmail'] ?? 'Customer')
        .toString();
    final String phone = (address['phone'] ?? '').toString();
    final String email = (order['userEmail'] ?? '').toString();
    final String fullAddress = [
      address['address'],
      address['city'],
      address['state'],
      address['pincode'],
    ].where((p) => p != null && p.toString().trim().isNotEmpty).join(', ');

    // Payment
    final String method = (order['paymentMethod'] ?? '').toString();
    final String payment = (order['paymentStatus'] ?? '').toString();
    final DateTime? paidAt = _time(order['paidAt']);

    // Timeline (only steps that actually happened)
    final List<_Event> events = [
      _Event('Order Placed', 'Order placed', _time(order['createdAt'])),
      _Event('Confirmed', 'Confirmed', _time(times['confirmed'])),
      _Event(
        'Preparing',
        'Preparing',
        _time(times['preparing']) ?? _time(times['readyForPickup']),
      ),
      _Event(
        'Out for Delivery',
        'Out for delivery',
        _time(times['outForDelivery']),
      ),
      _Event('Delivered', 'Delivered', _time(times['delivered'])),
      _Event('Cancelled', 'Cancelled', _time(times['cancelled'])),
    ];

    final List<_Event> happened = [
      for (final e in events)
        if (e.time != null || e.status == 'Order Placed') e,
    ];

    // Cancellation
    String cancelText = '';
    if (status == 'Cancelled') {
      final String by = (order['cancelledBy'] ?? '').toString();
      final String reason = (order['cancelReason'] ?? '').toString().trim();
      final String who = by == 'customer'
          ? 'Cancelled by the customer'
          : (by == 'admin' ? 'Cancelled by the store' : 'Cancelled');

      cancelText = reason.isEmpty ? who : '$who\nReason: $reason';
    }

    final String partnerText = [
      partner['name'],
      partner['phone'],
    ].where((p) => p != null && p.toString().trim().isNotEmpty).join('  •  ');

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 740),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // HEADER
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(22, 16, 10, 16),
              decoration: const BoxDecoration(
                gradient: AppColors.brandGradient,
              ),
              child: Row(
                children: [
                  const Icon(Icons.receipt_long_rounded, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Order details',
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            color: Colors.white70,
                          ),
                        ),
                        Text(
                          '#$orderId',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy order ID',
                    icon: const Icon(Icons.copy_rounded, color: Colors.white),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: orderId));

                      if (!context.mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Order ID copied')),
                      );
                    },
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // BODY
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusChip(status),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Placed on ${_format(_time(order['createdAt']))}',
                            style: GoogleFonts.poppins(
                              fontSize: 12.5,
                              color: AppColors.mutedText,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    _Section(
                      icon: Icons.person_outline_rounded,
                      title: 'Customer & delivery address',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _line(name, bold: true),
                          if (phone.isNotEmpty) _line(phone),
                          if (email.isNotEmpty) _line(email),
                          if (fullAddress.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            _line(fullAddress),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    _Section(
                      icon: Icons.shopping_basket_outlined,
                      title: 'Items (${items.length})',
                      child: items.isEmpty
                          ? _line('No items found for this order')
                          : Column(
                              children: [
                                _itemRow(
                                  'Product',
                                  'Price',
                                  'Qty',
                                  'Total',
                                  header: true,
                                ),
                                const Divider(height: 14),
                                ...items.map(
                                  (item) => _itemRow(
                                    (item['productName'] ?? 'Product')
                                        .toString(),
                                    _money(_num(item['price'])),
                                    '${_num(item['quantity']).toInt()}',
                                    _money(_num(item['totalPrice'])),
                                  ),
                                ),
                              ],
                            ),
                    ),

                    const SizedBox(height: 14),

                    _Section(
                      icon: Icons.payments_outlined,
                      title: 'Payment',
                      child: Column(
                        children: [
                          _pair('Items total', _money(itemsTotal)),
                          if (hasDelivery)
                            _pair(
                              'Delivery',
                              delivery == 0 ? 'FREE' : _money(delivery),
                            ),
                          const Divider(height: 18),
                          _pair('Order total', _money(total), strong: true),
                          const SizedBox(height: 8),
                          _pair('Method', method.isEmpty ? '-' : method),
                          _pair('Status', payment.isEmpty ? '-' : payment),
                          if (paidAt != null) _pair('Paid on', _format(paidAt)),
                        ],
                      ),
                    ),

                    if (partnerText.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _Section(
                        icon: Icons.delivery_dining_rounded,
                        title: 'Delivery partner',
                        child: _line(partnerText),
                      ),
                    ],

                    if (cancelText.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _Section(
                        icon: Icons.info_outline_rounded,
                        title: 'Cancellation',
                        child: _line(cancelText),
                      ),
                    ],

                    const SizedBox(height: 14),

                    _Section(
                      icon: Icons.timeline_rounded,
                      title: 'Order timeline',
                      child: Column(
                        children: [
                          for (int i = 0; i < happened.length; i++)
                            _timelineRow(happened[i], i == happened.length - 1),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // FOOTER
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ───────── small builders ─────────

  Widget _line(String text, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Text(
        text,
        style: GoogleFonts.poppins(
          fontSize: 13,
          height: 1.45,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          color: AppColors.darkText,
        ),
      ),
    );
  }

  Widget _pair(String label, String value, {bool strong = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.poppins(
              fontSize: strong ? 14 : 12.5,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
              color: strong ? AppColors.darkText : AppColors.mutedText,
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: GoogleFonts.poppins(
                fontSize: strong ? 16 : 12.5,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                color: strong ? AppColors.green : AppColors.darkText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _itemRow(
    String name,
    String price,
    String qty,
    String total, {
    bool header = false,
  }) {
    final TextStyle style = GoogleFonts.poppins(
      fontSize: header ? 11.5 : 12.5,
      fontWeight: header ? FontWeight.w700 : FontWeight.w500,
      color: header ? AppColors.mutedText : AppColors.darkText,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(flex: 5, child: Text(name, style: style)),
          Expanded(
            flex: 2,
            child: Text(price, textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            flex: 1,
            child: Text(qty, textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            flex: 2,
            child: Text(total, textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }

  Widget _timelineRow(_Event event, bool last) {
    final bool cancelled = event.status == 'Cancelled';
    final Color color = cancelled
        ? _orangeDark
        : AppColors.statusColor(event.status);

    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Row(
        children: [
          Container(
            height: 10,
            width: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              event.label,
              style: GoogleFonts.poppins(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.darkText,
              ),
            ),
          ),
          Text(
            _format(event.time),
            style: GoogleFonts.poppins(
              fontSize: 12,
              color: AppColors.mutedText,
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: AppColors.green),
              const SizedBox(width: 8),
              Text(
                title,
                style: GoogleFonts.poppins(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.darkText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}
