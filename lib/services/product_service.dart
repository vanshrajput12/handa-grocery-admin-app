import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:csv/csv.dart';

import '../models/product_model.dart';

/// How a stock change is applied.
enum StockMode { add, reduce, set }

/// Where a product stands against its minimum stock.
enum StockLevel { notTracked, ok, low, out }

/// Thrown when a stock change is not allowed. The message is shown to admin.
class StockUpdateException implements Exception {
  const StockUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Stock rules shared by the admin screens.
class StockPolicy {
  const StockPolicy._();

  /// Minimum stock used when a product has none of its own.
  /// Keep it equal to DEFAULT_MIN_STOCK in the Apps Script.
  static const int defaultMinStock = 5;

  /// null = stock is not set for this product.
  static int? stockOf(Map<String, dynamic> data) {
    final dynamic value = data['stockQuantity'];
    return value is num ? value.toInt() : null;
  }

  static bool hasCustomMin(Map<String, dynamic> data) =>
      data['minStock'] is num && (data['minStock'] as num) >= 0;

  static int minOf(Map<String, dynamic> data) {
    final dynamic value = data['minStock'];

    if (value is num && value >= 0) return value.toInt();

    return defaultMinStock;
  }

  static StockLevel levelOf(Map<String, dynamic> data) {
    final int? stock = stockOf(data);

    if (stock == null) return StockLevel.notTracked;
    if (stock <= 0 || data['isAvailable'] == false) return StockLevel.out;
    if (stock <= minOf(data)) return StockLevel.low;

    return StockLevel.ok;
  }

  /// Level of a stock number against a minimum.
  static StockLevel levelFor(int stock, int min) {
    if (stock <= 0) return StockLevel.out;
    if (stock <= min) return StockLevel.low;
    return StockLevel.ok;
  }

  /// The text saved in stockAlertLevel (read by the Apps Script).
  static String levelName(StockLevel level) {
    switch (level) {
      case StockLevel.out:
        return 'out';
      case StockLevel.low:
        return 'low';
      case StockLevel.ok:
      case StockLevel.notTracked:
        return 'ok';
    }
  }
}

class ProductService {
  ProductService({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  /// Largest stock number the admin can enter (guards against typos).
  static const int maxStock = 100000;

  // Watch all categories.
  Stream<List<String>> watchCategories() {
    return _db.collection('categories').snapshots().map((snap) {
      final docs = snap.docs.toList()
        ..sort((a, b) {
          final aT = a.data()['createdAt'] as Timestamp?;
          final bT = b.data()['createdAt'] as Timestamp?;

          return (aT?.millisecondsSinceEpoch ?? 0)
              .compareTo(bT?.millisecondsSinceEpoch ?? 0);
        });

      return docs.map((d) => d.id).toList();
    });
  }

  // Add category.
  Future<void> addCategory(String name) {
    return _db.collection('categories').doc(name).set({
      'name': name,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  // Watch products in one category.
  Stream<List<ProductModel>> watchCategory(String category) {
    return _db.collection(category).snapshots().map(
          (snap) =>
          snap.docs.map((d) => ProductModel.fromDoc(category, d)).toList(),
    );
  }

  /// Every product document of every category, live. Emits only once every
  /// category has delivered its first result, so the first list is complete.
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  watchAllProductDocs() {
    late final StreamController<
        List<QueryDocumentSnapshot<Map<String, dynamic>>>> controller;

    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? categorySub;
    final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
    productSubs = {};
    final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>
    docsByCategory = {};
    Set<String> categories = {};

    void emit() {
      if (controller.isClosed) return;

      // Wait until every category has delivered its first result.
      if (!categories.every(docsByCategory.containsKey)) return;

      controller.add([
        for (final String category in categories)
          ...?docsByCategory[category],
      ]);
    }

    controller = StreamController<
        List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      onListen: () {
        categorySub = _db.collection('categories').snapshots().listen(
              (snapshot) {
            categories = snapshot.docs
                .map((d) => d.id.trim())
                .where((name) => name.isNotEmpty)
                .toSet();

            // Stop listening to deleted categories
            for (final String removed in productSubs.keys
                .where((c) => !categories.contains(c))
                .toList()) {
              productSubs.remove(removed)?.cancel();
              docsByCategory.remove(removed);
            }

            // Start listening to new categories
            for (final String category in categories) {
              if (productSubs.containsKey(category)) continue;

              productSubs[category] = _db.collection(category).snapshots().listen(
                    (products) {
                  docsByCategory[category] = products.docs;
                  emit();
                },
                onError: controller.addError,
              );
            }

            emit();
          },
          onError: controller.addError,
        );
      },
      onCancel: () async {
        await categorySub?.cancel();

        for (final sub in productSubs.values) {
          await sub.cancel();
        }

        productSubs.clear();
        docsByCategory.clear();
      },
    );

    return controller.stream;
  }

  // Add product.
  Future<void> addProduct({
    required String category,
    required Map<String, dynamic> data,
  }) {
    return _db.collection(category).add({
      ...data,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // Update product.
  Future<void> updateProduct({
    required ProductModel product,
    required Map<String, dynamic> changes,
  }) {
    return _db.collection(product.category).doc(product.id).update({
      ...changes,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // Delete product.
  Future<void> deleteProduct(ProductModel product) {
    return _db.collection(product.category).doc(product.id).delete();
  }

  // ============================================================
  // STOCK
  //
  // Runs in a transaction, so it can never clash with a customer order
  // placed at the same moment. Returns the new stock.
  // ============================================================

  Future<int> updateStock({
    required DocumentReference<Map<String, dynamic>> reference,
    required StockMode mode,
    required int amount,
  }) async {
    if (amount < 0) {
      throw const StockUpdateException('Enter zero or a positive number.');
    }

    if (amount > maxStock) {
      throw const StockUpdateException(
        'That number is too large. The maximum is $maxStock.',
      );
    }

    if (mode != StockMode.set && amount == 0) {
      throw const StockUpdateException('Enter a number greater than zero.');
    }

    String? problem;
    int result = 0;

    await _db.runTransaction((transaction) async {
      problem = null;

      final snapshot = await transaction.get(reference);
      final Map<String, dynamic>? data = snapshot.data();

      if (!snapshot.exists || data == null) {
        problem = 'This product no longer exists.';
        return;
      }

      final int? current = StockPolicy.stockOf(data);

      int next;

      switch (mode) {
        case StockMode.add:
          next = (current ?? 0) + amount;
          break;

        case StockMode.reduce:
          if (current == null) {
            problem = 'Stock is not set yet. Use "Set exact" first.';
            return;
          }
          if (amount > current) {
            problem = 'You can reduce by at most $current (the current stock).';
            return;
          }
          next = current - amount;
          break;

        case StockMode.set:
          next = amount;
          break;
      }

      if (next < 0) {
        problem = 'Stock cannot be negative.';
        return;
      }

      if (next > maxStock) {
        problem = 'Stock cannot be more than $maxStock.';
        return;
      }

      final StockLevel level = StockPolicy.levelFor(
        next,
        StockPolicy.minOf(data),
      );

      transaction.update(reference, {
        'stockQuantity': next,
        // Availability follows the stock: zero = unavailable.
        'isAvailable': next > 0,
        // What the admin has just seen. The low-stock emails compare against
        // this, so a change made here never triggers a repeat alert.
        'stockAlertLevel': StockPolicy.levelName(level),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      result = next;
    });

    final String? failure = problem;
    if (failure != null) throw StockUpdateException(failure);

    return result;
  }

  /// Sets the minimum stock of a product (null = use the default).
  Future<void> setMinStock({
    required DocumentReference<Map<String, dynamic>> reference,
    int? minStock,
  }) async {
    if (minStock != null && (minStock < 0 || minStock > maxStock)) {
      throw const StockUpdateException(
        'Enter a minimum between 0 and $maxStock.',
      );
    }

    String? problem;

    await _db.runTransaction((transaction) async {
      problem = null;

      final snapshot = await transaction.get(reference);
      final Map<String, dynamic>? data = snapshot.data();

      if (!snapshot.exists || data == null) {
        problem = 'This product no longer exists.';
        return;
      }

      final Map<String, dynamic> updates = {
        'minStock': minStock ?? FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

      final int? stock = StockPolicy.stockOf(data);

      if (stock != null) {
        final StockLevel level = StockPolicy.levelFor(
          stock,
          minStock ?? StockPolicy.defaultMinStock,
        );

        updates['stockAlertLevel'] = StockPolicy.levelName(level);
      }

      transaction.update(reference, updates);
    });

    final String? failure = problem;
    if (failure != null) throw StockUpdateException(failure);
  }

  // IMPORT PRODUCTS FROM CSV
  //
  // Safe to run many times: a product that already exists (same category +
  // same name, ignoring capital letters and extra spaces) is UPDATED, never
  // added a second time. An image you already set by hand is kept.
  // Stock is never touched by the import.
  Future<int> importProductsFromCsv(List<int> bytes) async {
    final csvString = utf8.decode(bytes, allowMalformed: true);

    final rows = csv.decode(csvString);

    if (rows.length < 2) {
      throw Exception('CSV file contains no products.');
    }

    final headers = rows.first
        .map((e) => e.toString().replaceFirst('\uFEFF', '').trim())
        .toList();

    int column(String name) => headers.indexOf(name);

    final nameIndex = column('Product Name');
    final categoryIndex = column('Category');
    final priceIndex = column('Price (INR)');
    final descriptionIndex = column('Description');

    // New file uses "Product Image URL"; the old file used a search link.
    var imageIndex = column('Product Image URL');
    if (imageIndex == -1) imageIndex = column('Product/Image Search Link');

    if ([
      nameIndex,
      categoryIndex,
      priceIndex,
      descriptionIndex,
    ].contains(-1)) {
      throw Exception('Invalid CSV format. Please use the Handa Grocery CSV.');
    }

    String key(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

    // Keyed by "category|name" so a repeated row in the CSV is merged.
    final products = <String, Map<String, String>>{};
    final categories = <String>{};

    for (int i = 1; i < rows.length; i++) {
      final row = rows[i];

      if (row.every((value) => value.toString().trim().isEmpty)) {
        continue;
      }

      if (row.length <= descriptionIndex) continue;

      final name = row[nameIndex].toString().trim();
      final category = row[categoryIndex].toString().trim();
      final price = row[priceIndex].toString().trim();
      final description = row[descriptionIndex].toString().trim();

      if (name.isEmpty || category.isEmpty || price.isEmpty) {
        continue;
      }

      final image = imageIndex >= 0 && row.length > imageIndex
          ? row[imageIndex].toString().trim()
          : '';

      products['${key(category)}|${key(name)}'] = {
        'name': name,
        'category': category,
        'price': price,
        'description': description,
        'image': image.startsWith('http') ? image : '',
      };

      categories.add(category);
    }

    if (products.isEmpty) {
      throw Exception('No valid products found in CSV.');
    }

    // STEP 1: Register categories first.
    // Your Firestore security rules require category documents to exist
    // before products can be written.

    final categoryBatch = _db.batch();

    for (final category in categories) {
      categoryBatch.set(
        _db.collection('categories').doc(category),
        {
          'name': category,
          'createdAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    }

    await categoryBatch.commit();

    // STEP 2: Read what is already in each category.
    // name -> (document, does it already have an image?)

    final existingProducts =
    <String, Map<String, ({DocumentReference ref, bool hasImage})>>{};

    for (final category in categories) {
      final snapshot = await _db.collection(category).get();

      final existing = <String, ({DocumentReference ref, bool hasImage})>{};

      for (final doc in snapshot.docs) {
        final data = doc.data();
        final existingName =
        (data['name'] ?? data['text'] ?? '').toString().trim();

        if (existingName.isNotEmpty) {
          existing[key(existingName)] = (
          ref: doc.reference,
          hasImage: (data['image'] ?? '').toString().trim().isNotEmpty,
          );
        }
      }

      existingProducts[category] = existing;
    }

    // STEP 3: Write in batches (update if it exists, otherwise create).

    final list = products.values.toList();
    int imported = 0;

    for (int start = 0; start < list.length; start += 450) {
      final batch = _db.batch();

      final end = (start + 450 < list.length) ? start + 450 : list.length;

      for (int i = start; i < end; i++) {
        final product = list[i];

        final category = product['category']!;
        final name = product['name']!;
        final image = product['image']!;

        final existing = existingProducts[category]![key(name)];
        final docRef = existing?.ref ?? _db.collection(category).doc();

        final data = <String, dynamic>{
          'name': name,
          'text': name,
          'price': product['price'],
          'description': product['description'],
          'updatedAt': FieldValue.serverTimestamp(),
        };

        // New product: use the CSV image.
        // Existing product: only fill the image if it has none yet.
        if (existing == null) {
          data['image'] = image;
          data['createdAt'] = FieldValue.serverTimestamp();
        } else if (!existing.hasImage && image.isNotEmpty) {
          data['image'] = image;
        }

        batch.set(docRef, data, SetOptions(merge: true));

        imported++;
      }

      await batch.commit();
    }

    return imported;
  }
}