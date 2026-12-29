import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

// Adjust this path to where app_theme.dart lives in your admin project.
import '../../../core/theme/app_theme.dart';
import '../../../services/order_service.dart';
import '../cubit/orders_cubit.dart';
import 'order_detail_dialog_page.dart';

// Darker orange for text on white (AppColors.orange is for fills).
const Color _orangeDark = Color(0xFFC25E00);

// ───────────────────────── Filters & helpers ─────────────────────────

enum _OrderFilter {
  all,
  newOrders,
  inProgress,
  outForDelivery,
  delivered,
  cancelled,
}

extension _OrderFilterLabel on _OrderFilter {
  String get label {
    switch (this) {
      case _OrderFilter.all:
        return 'All';
      case _OrderFilter.newOrders:
        return 'New';
      case _OrderFilter.inProgress:
        return 'In progress';
      case _OrderFilter.outForDelivery:
        return 'Out for delivery';
      case _OrderFilter.delivered:
        return 'Delivered';
      case _OrderFilter.cancelled:
        return 'Cancelled';
    }
  }
}

String _statusOf(Map<String, dynamic> order) =>
    (order['orderStatus'] ?? 'Order Placed').toString();

bool _inFilter(String status, _OrderFilter filter) {
  switch (filter) {
    case _OrderFilter.all:
      return true;
    case _OrderFilter.newOrders:
      return status == 'Order Placed';
    case _OrderFilter.inProgress:
      return status == 'Confirmed' ||
          status == 'Preparing' ||
          status == 'Ready for Pickup';
    case _OrderFilter.outForDelivery:
      return status == 'Out for Delivery';
    case _OrderFilter.delivered:
      return status == 'Delivered';
    case _OrderFilter.cancelled:
      return status == 'Cancelled';
  }
}

bool _matchesQuery(Map<String, dynamic> order, String query) {
  if (query.isEmpty) return true;

  final Map<String, dynamic> addr = order['deliveryAddress'] is Map
      ? Map<String, dynamic>.from(order['deliveryAddress'] as Map)
      : <String, dynamic>{};

  final List<String> parts = [
    order['orderId']?.toString() ?? '',
    order['userEmail']?.toString() ?? '',
    addr['name']?.toString() ?? '',
    addr['phone']?.toString() ?? '',
    addr['city']?.toString() ?? '',
    addr['pincode']?.toString() ?? '',
  ];

  final rawItems = order['items'];
  if (rawItems is List) {
    for (final item in rawItems) {
      if (item is Map) parts.add(item['productName']?.toString() ?? '');
    }
  }

  return parts.join(' ').toLowerCase().contains(query);
}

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

String _formatDate(dynamic value) {
  if (value is! Timestamp) return '';

  final DateTime d = value.toDate();

  const List<String> months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  final int hour = d.hour > 12
      ? d.hour - 12
      : d.hour == 0
      ? 12
      : d.hour;
  final String minute = d.minute.toString().padLeft(2, '0');
  final String period = d.hour >= 12 ? 'PM' : 'AM';

  return '${d.day} ${months[d.month - 1]}, $hour:$minute $period';
}

// ───────────────────────── Page ─────────────────────────

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});

  /// The statuses an admin can choose (see OrderFlow). "Order Placed" is the
  /// pending step. Older orders may still carry "Ready for Pickup".
  static const statuses = [
    'Order Placed',
    'Confirmed',
    'Preparing',
    'Out for Delivery',
    'Delivered',
    'Cancelled',
  ];

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  final TextEditingController _search = TextEditingController();
  _OrderFilter _filter = _OrderFilter.all;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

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

        final List<Map<String, dynamic>> all = state.orders;

        final Map<_OrderFilter, int> counts = {
          for (final f in _OrderFilter.values)
            f: all.where((o) => _inFilter(_statusOf(o), f)).length,
        };

        final List<Map<String, dynamic>> visible = all
            .where(
              (o) =>
          _inFilter(_statusOf(o), _filter) && _matchesQuery(o, _query),
        )
            .toList();

        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Header(
                total: all.length,
                newCount: counts[_OrderFilter.newOrders] ?? 0,
              ),
              const SizedBox(height: 16),
              _searchField(),
              const SizedBox(height: 12),
              _filterChips(counts),
              const SizedBox(height: 16),
              Expanded(
                child: visible.isEmpty
                    ? _CenterMessage(
                  icon: Icons.search_off_rounded,
                  title: 'No orders found',
                  subtitle: _query.isEmpty
                      ? 'There are no orders under "${_filter.label}" yet.'
                      : 'Nothing matches "${_search.text.trim()}".',
                  color: AppColors.green,
                )
                    : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: visible.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final order = visible[index];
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

  Widget _searchField() {
    final OutlineInputBorder normal = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: AppColors.border),
    );

    return TextField(
      controller: _search,
      onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
      style: GoogleFonts.poppins(fontSize: 13.5, color: AppColors.darkText),
      decoration: InputDecoration(
        hintText: 'Search by order ID, name, phone or product',
        hintStyle: GoogleFonts.poppins(
          fontSize: 13,
          color: AppColors.mutedText,
        ),
        prefixIcon: const Icon(Icons.search_rounded, color: AppColors.green),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
          icon: const Icon(Icons.close_rounded, size: 20),
          color: AppColors.mutedText,
          onPressed: () {
            _search.clear();
            setState(() => _query = '');
          },
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: normal,
        enabledBorder: normal,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.green, width: 1.6),
        ),
      ),
    );
  }

  Widget _filterChips(Map<_OrderFilter, int> counts) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _OrderFilter.values
            .map((f) => _filterChip(f, counts[f] ?? 0))
            .toList(),
      ),
    );
  }

  Widget _filterChip(_OrderFilter filter, int count) {
    final bool selected = _filter == filter;
    final bool highlight =
        filter == _OrderFilter.newOrders && count > 0 && !selected;

    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: GestureDetector(
        onTap: () => setState(() => _filter = filter),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppColors.green : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? AppColors.green
                  : (highlight ? AppColors.orange : AppColors.border),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                filter.label,
                style: GoogleFonts.poppins(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.darkText,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.25)
                      : (highlight ? AppColors.orange : AppColors.softGreen),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: (selected || highlight)
                        ? Colors.white
                        : AppColors.deepGreen,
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

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.total, required this.newCount});

  final int total;
  final int newCount;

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
                  newCount > 0
                      ? '$newCount new ${newCount == 1 ? 'order is' : 'orders are'} waiting for you'
                      : 'Accept orders and update their status',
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
                const Icon(
                  Icons.receipt_long_rounded,
                  color: Colors.white,
                  size: 18,
                ),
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

  /// Runs an update and shows the result. The cubit and messenger are taken
  /// before the await, so they stay valid even if this card disappears from
  /// the list (for example when the order moves to another tab).
  Future<void> _run(
      BuildContext context,
      Future<String?> Function(OrdersCubit cubit) action,
      String success,
      ) async {
    final OrdersCubit cubit = context.read<OrdersCubit>();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

    final String? error = await action(cubit);

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(error ?? success),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _viewDetails(BuildContext context) {
    final OrdersCubit cubit = context.read<OrdersCubit>();

    showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(
        value: cubit,
        child: OrderDetailsDialog(
          orderId: (order['orderId'] ?? '').toString(),
          fallback: order,
        ),
      ),
    );
  }

  Future<void> _accept(BuildContext context) {
    return _run(
      context,
          (cubit) => cubit.updateStatus(order, 'Confirmed'),
      'Order accepted',
    );
  }

  Future<void> _reject(BuildContext context, {required bool isNew}) async {
    final String? reason = await showDialog<String>(
      context: context,
      builder: (_) => _ReasonDialog(
        title: isNew ? 'Reject this order?' : 'Cancel this order?',
        confirmLabel: isNew ? 'Reject order' : 'Cancel order',
      ),
    );

    if (reason == null || !context.mounted) return;

    await _run(
      context,
          (cubit) => cubit.updateStatus(
        order,
        OrderFlow.cancelled,
        cancelReason: reason,
      ),
      isNew ? 'Order rejected' : 'Order cancelled',
    );
  }

  Future<void> _changeStatus(
      BuildContext context,
      String? status,
      String current,
      ) async {
    if (status == null || status == current) return;

    if (status == OrderFlow.cancelled) {
      await _reject(context, isNew: false);
      return;
    }

    Map<String, String>? partner;

    if (status == OrderFlow.outForDelivery) {
      partner = await showDialog<Map<String, String>>(
        context: context,
        builder: (_) => const _DeliveryPartnerDialog(),
      );

      // Dialog dismissed: do not change the status.
      if (partner == null || !context.mounted) return;
    }

    await _run(
      context,
          (cubit) => cubit.updateStatus(order, status, deliveryPartner: partner),
      'Status updated to $status',
    );
  }

  Future<void> _markCash(BuildContext context, String amount) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ConfirmDialog(
        title: 'Cash received?',
        message: 'Mark $amount as received for this order?',
        confirmLabel: 'Mark received',
      ),
    );

    if (confirmed != true || !context.mounted) return;

    await _run(
      context,
          (cubit) => cubit.markPaymentReceived(order),
      'Payment marked as received',
    );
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
    final currentStatus = _statusOf(order);

    final bool isNew = currentStatus == 'Order Placed';
    final bool isDelivered = currentStatus == 'Delivered';
    final bool cashPending = isDelivered &&
        payStatus.toLowerCase() != 'paid' &&
        method.toLowerCase().contains('cash');

    final String placedAt = _formatDate(order['createdAt']);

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

    // Who cancelled, and why
    String cancelText = '';
    if (currentStatus == OrderFlow.cancelled) {
      final String by = (order['cancelledBy'] ?? '').toString();
      final String reason = (order['cancelReason'] ?? '').toString().trim();
      final String who = by == 'customer'
          ? 'Cancelled by customer'
          : (by == 'admin' ? 'Cancelled by store' : 'Cancelled');

      cancelText = reason.isEmpty ? who : '$who: $reason';
    }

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
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    StatusChip(currentStatus),
                                    if (isNew)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.orange,
                                          borderRadius:
                                          BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          'NEW',
                                          style: GoogleFonts.poppins(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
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
                        icon: Icons.schedule_rounded,
                        text: placedAt.isEmpty ? '' : 'Placed on $placedAt',
                      ),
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
                        text: cancelText,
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
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppColors.border),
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

                      const SizedBox(height: 6),

                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => _viewDetails(context),
                          icon: const Icon(
                            Icons.visibility_outlined,
                            size: 18,
                          ),
                          label: Text(
                            'View details',
                            style: GoogleFonts.poppins(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.green,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      // New orders: accept or reject. Everything else: status.
                      if (isNew)
                        _newOrderButtons(context)
                      else
                        _statusDropdown(context, currentStatus, options, locked),

                      if (cashPending) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => _markCash(
                              context,
                              _money(order['totalAmount']),
                            ),
                            icon: const Icon(Icons.payments_outlined, size: 18),
                            label: Text(
                              'Mark cash received',
                              style: GoogleFonts.poppins(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.green,
                              side: const BorderSide(
                                color: AppColors.green,
                                width: 1.3,
                              ),
                              minimumSize: const Size(0, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ],

                      if (locked && !cashPending) ...[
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

  Widget _newOrderButtons(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _reject(context, isNew: true),
            icon: const Icon(Icons.close_rounded, size: 18),
            label: Text(
              'Reject',
              style: GoogleFonts.poppins(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: _orangeDark,
              side: BorderSide(
                color: AppColors.orange.withValues(alpha: 0.7),
                width: 1.3,
              ),
              minimumSize: const Size(0, 46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton.icon(
            onPressed: () => _accept(context),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(
              'Accept order',
              style: GoogleFonts.poppins(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              foregroundColor: Colors.white,
              elevation: 0,
              minimumSize: const Size(0, 46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusDropdown(
      BuildContext context,
      String currentStatus,
      List<String> options,
      bool locked,
      ) {
    return Row(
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
            padding: const EdgeInsets.symmetric(horizontal: 14),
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
                            color: AppColors.statusColor(status),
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
                    : (status) => _changeStatus(context, status, currentStatus),
              ),
            ),
          ),
        ),
      ],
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

/// Asks for a short reason (shown to the customer). Returns null if dismissed.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.confirmLabel});

  final String title;
  final String confirmLabel;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  static const List<String> _quickReasons = [
    'Out of stock',
    'Outside delivery area',
    'Store is closed',
    'Customer not reachable',
  ];

  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String text = _controller.text.trim();

    if (text.length < 3) {
      setState(() => _error = 'Please add a short reason');
      return;
    }

    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final OutlineInputBorder normal = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.border),
    );

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        widget.title,
        style: GoogleFonts.poppins(
          fontWeight: FontWeight.w700,
          color: AppColors.darkText,
        ),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The customer will see this reason. This cannot be undone.',
              style: GoogleFonts.poppins(
                fontSize: 13,
                color: AppColors.mutedText,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _quickReasons
                  .map(
                    (reason) => ActionChip(
                  label: Text(
                    reason,
                    style: GoogleFonts.poppins(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.deepGreen,
                    ),
                  ),
                  backgroundColor: AppColors.softGreen,
                  side: BorderSide.none,
                  onPressed: () {
                    setState(() {
                      _controller.text = reason;
                      _controller.selection = TextSelection.collapsed(
                        offset: reason.length,
                      );
                      _error = null;
                    });
                  },
                ),
              )
                  .toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              maxLength: 100,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              style: GoogleFonts.poppins(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Reason',
                errorText: _error,
                counterText: '',
                filled: true,
                fillColor: AppColors.background,
                border: normal,
                enabledBorder: normal,
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide:
                  const BorderSide(color: AppColors.green, width: 1.4),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'Back',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.green,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.orange,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            widget.confirmLabel,
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
  });

  final String title;
  final String message;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        title,
        style: GoogleFonts.poppins(
          fontWeight: FontWeight.w700,
          color: AppColors.darkText,
        ),
      ),
      content: Text(
        message,
        style: GoogleFonts.poppins(fontSize: 13, color: AppColors.mutedText),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            'Back',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.green,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.green,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            confirmLabel,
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