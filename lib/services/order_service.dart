import 'package:cloud_firestore/cloud_firestore.dart';

/// Thrown when an order update is not allowed. The message is shown to admin.
class OrderUpdateException implements Exception {
  const OrderUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The allowed order lifecycle. Status names match what is already stored
/// in Firestore, so existing orders keep working.
class OrderFlow {
  const OrderFlow._();

  static const String cancelled = 'Cancelled';
  static const String outForDelivery = 'Out for Delivery';

  static const List<String> forwardSteps = [
    'Order Placed',
    'Confirmed',
    'Preparing',
    'Ready for Pickup',
    'Out for Delivery',
    'Delivered',
  ];

  static bool isFinal(String status) =>
      status == 'Delivered' || status == cancelled;

  /// Statuses an order may move to from [current] (empty when final).
  static List<String> allowedNext(String current) {
    if (isFinal(current)) return const [];

    final int index = forwardSteps.indexOf(current);
    final List<String> next = index == -1
        ? List<String>.from(forwardSteps)
        : forwardSteps.sublist(index + 1);

    return [...next, cancelled];
  }

  /// Key used inside the statusTimes map (no spaces, safe as a field path).
  static String timeKey(String status) {
    switch (status) {
      case 'Order Placed':
        return 'placed';
      case 'Confirmed':
        return 'confirmed';
      case 'Preparing':
        return 'preparing';
      case 'Ready for Pickup':
        return 'readyForPickup';
      case 'Out for Delivery':
        return 'outForDelivery';
      case 'Delivered':
        return 'delivered';
      case 'Cancelled':
        return 'cancelled';
      default:
        return status.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    }
  }
}

class OrderService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  Stream<List<Map<String, dynamic>>> watchOrders() {
    return _db.collectionGroup('orders').snapshots().map((snapshot) {
      final orders = snapshot.docs.map((doc) {
        return {
          ...doc.data(),
          'orderId': doc.id,
          'userId': doc.reference.parent.parent?.id ?? '',
          '_reference': doc.reference,
        };
      }).toList();

      orders.sort((a, b) {
        final aDate = a['createdAt'];
        final bDate = b['createdAt'];

        final aTime = aDate is Timestamp ? aDate.millisecondsSinceEpoch : 0;
        final bTime = bDate is Timestamp ? bDate.millisecondsSinceEpoch : 0;

        return bTime.compareTo(aTime);
      });

      return orders;
    });
  }

  /// Moves an order to [status].
  ///
  /// The current status is re-read inside a transaction, so a change made by
  /// the customer (cancel) or another admin a moment ago is never overwritten.
  Future<void> updateOrderStatus(
      Map<String, dynamic> order,
      String status, {
        Map<String, String>? deliveryPartner,
        String? cancelReason,
      }) async {
    final reference = order['_reference'];

    if (reference is! DocumentReference<Map<String, dynamic>>) {
      throw const OrderUpdateException('Invalid order reference.');
    }

    await _db.runTransaction((transaction) async {
      final snapshot = await transaction.get(reference);
      final Map<String, dynamic>? data = snapshot.data();

      if (!snapshot.exists || data == null) {
        throw const OrderUpdateException('This order no longer exists.');
      }

      final String current = (data['orderStatus'] ?? 'Order Placed').toString();

      if (current == status) return;

      if (OrderFlow.isFinal(current)) {
        throw OrderUpdateException(
          'This order is already $current and can no longer be changed.',
        );
      }

      if (!OrderFlow.allowedNext(current).contains(status)) {
        throw OrderUpdateException(
          'An order cannot move from $current to $status.',
        );
      }

      final Map<String, dynamic> updates = {
        'orderStatus': status,
        'updatedAt': FieldValue.serverTimestamp(),
        'statusTimes.${OrderFlow.timeKey(status)}':
        FieldValue.serverTimestamp(),
      };

      if (status == OrderFlow.cancelled) {
        updates['cancelledBy'] = 'admin';

        final String reason = (cancelReason ?? '').trim();
        if (reason.isNotEmpty) {
          updates['cancelReason'] = reason;
        }
      }

      if (status == OrderFlow.outForDelivery && deliveryPartner != null) {
        final String name = (deliveryPartner['name'] ?? '').trim();
        final String phone = (deliveryPartner['phone'] ?? '').trim();

        if (name.isNotEmpty) {
          updates['deliveryPartner'] = {'name': name, 'phone': phone};
        }
      }

      transaction.update(reference, updates);
    });
  }

  /// Marks the payment of a delivered order as received (Cash on Delivery).
  /// Safe to call twice: an order that is already paid is left unchanged.
  Future<void> markPaymentReceived(Map<String, dynamic> order) async {
    final reference = order['_reference'];

    if (reference is! DocumentReference<Map<String, dynamic>>) {
      throw const OrderUpdateException('Invalid order reference.');
    }

    await _db.runTransaction((transaction) async {
      final snapshot = await transaction.get(reference);
      final Map<String, dynamic>? data = snapshot.data();

      if (!snapshot.exists || data == null) {
        throw const OrderUpdateException('This order no longer exists.');
      }

      final String status = (data['orderStatus'] ?? '').toString();
      final String payment = (data['paymentStatus'] ?? '').toString();

      if (status != 'Delivered') {
        throw const OrderUpdateException(
          'Cash can only be marked as received after the order is delivered.',
        );
      }

      if (payment.toLowerCase() == 'paid') return;

      transaction.update(reference, {
        'paymentStatus': 'Paid',
        'paidAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}