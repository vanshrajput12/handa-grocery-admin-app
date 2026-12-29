import 'package:cloud_firestore/cloud_firestore.dart';

/// Thrown when an order update is not allowed. The message is shown to admin.
class OrderUpdateException implements Exception {
  const OrderUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The order lifecycle, shared by every screen:
///
///   Order Placed (pending) -> Confirmed -> Preparing -> Out for Delivery
///   -> Delivered, and Cancelled at any point before delivery.
///
/// An order can only move forward. Delivered and Cancelled are final.
class OrderFlow {
  const OrderFlow._();

  static const String placed = 'Order Placed';
  static const String confirmed = 'Confirmed';
  static const String preparing = 'Preparing';
  static const String outForDelivery = 'Out for Delivery';
  static const String delivered = 'Delivered';
  static const String cancelled = 'Cancelled';

  /// Older orders may still carry this value. It is no longer offered to the
  /// admin and is treated like "Preparing".
  static const String legacyReadyForPickup = 'Ready for Pickup';

  /// The statuses an admin can choose, in order.
  static const List<String> forwardSteps = [
    placed,
    confirmed,
    preparing,
    outForDelivery,
    delivered,
  ];

  /// Position in the flow. -1 for an unknown value.
  static int rankOf(String status) {
    switch (status) {
      case placed:
        return 0;
      case confirmed:
        return 1;
      case preparing:
      case legacyReadyForPickup:
        return 2;
      case outForDelivery:
        return 3;
      case delivered:
        return 4;
      default:
        return -1;
    }
  }

  static bool isFinal(String status) =>
      status == delivered || status == cancelled;

  /// Statuses an order may move to from [current] (empty when final).
  static List<String> allowedNext(String current) {
    if (isFinal(current)) return const [];

    final int found = rankOf(current);
    final int rank = found < 0 ? 0 : found;

    return [
      ...forwardSteps.where((status) => rankOf(status) > rank),
      cancelled,
    ];
  }

  /// Key used inside the statusTimes map (no spaces, safe as a field path).
  static String timeKey(String status) {
    switch (status) {
      case placed:
        return 'placed';
      case confirmed:
        return 'confirmed';
      case preparing:
        return 'preparing';
      case legacyReadyForPickup:
        return 'readyForPickup';
      case outForDelivery:
        return 'outForDelivery';
      case delivered:
        return 'delivered';
      case cancelled:
        return 'cancelled';
      default:
        return status.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    }
  }
}

/// Units of a cancelled order that go back on the shelf.
class _Release {
  const _Release(this.reference, this.newStock);

  final DocumentReference<Map<String, dynamic>> reference;
  final int newStock;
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
  /// Cancelling also returns the stock the order was holding, exactly once.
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

      final String current = (data['orderStatus'] ?? OrderFlow.placed)
          .toString();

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

      // All reads first...
      final List<_Release> releases = status == OrderFlow.cancelled
          ? await _collectReleases(transaction, reference.id, data)
          : <_Release>[];

      // ...then all writes.
      for (final _Release release in releases) {
        transaction.update(release.reference, {
          'stockQuantity': release.newStock,
          'isAvailable': release.newStock > 0,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastOrderId': reference.id,
          'reservations.${reference.id}': FieldValue.delete(),
        });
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

  /// Works out which products get stock back, from the record each product
  /// keeps of this order (reservations.<orderId>). Products that were deleted
  /// or no longer track stock are skipped. Orders placed before reservations
  /// existed have no record, so nothing is returned for them.
  Future<List<_Release>> _collectReleases(
    Transaction transaction,
    String orderId,
    Map<String, dynamic> orderData,
  ) async {
    final dynamic rawLines = orderData['stockLines'];

    if (rawLines is! Map) return <_Release>[];

    final List<_Release> releases = [];

    for (final dynamic rawKey in rawLines.keys) {
      final String key = rawKey.toString();

      // Key format: <category>__<productId>. Product IDs never contain "__".
      final int split = key.lastIndexOf('__');
      if (split <= 0 || split + 2 >= key.length) continue;

      final String category = key.substring(0, split);
      final String productId = key.substring(split + 2);

      if (category.contains('/') ||
          category == 'users' ||
          category == 'categories') {
        continue;
      }

      final DocumentReference<Map<String, dynamic>> reference = _db
          .collection(category)
          .doc(productId);

      final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction
          .get(reference);

      final Map<String, dynamic>? product = snapshot.data();

      if (!snapshot.exists || product == null) continue;

      final dynamic reservations = product['reservations'];
      if (reservations is! Map) continue;

      final dynamic held = reservations[orderId];
      final dynamic stock = product['stockQuantity'];

      if (held is! num || held <= 0 || stock is! num) continue;

      releases.add(_Release(reference, stock.toInt() + held.toInt()));
    }

    return releases;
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

      if (status != OrderFlow.delivered) {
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
