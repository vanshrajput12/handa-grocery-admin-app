import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:csv/csv.dart';
import '../models/product_model.dart';

class ProductService {
  ProductService({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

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

  // IMPORT PRODUCTS FROM CSV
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
    final imageIndex = column('Product/Image Search Link');

    if ([
      nameIndex,
      categoryIndex,
      priceIndex,
      descriptionIndex,
    ].contains(-1)) {
      throw Exception('Invalid CSV format. Please use the Handa Grocery CSV.');
    }

    final products = <Map<String, String>>[];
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

      final imageSearchLink = imageIndex >= 0 && row.length > imageIndex
          ? row[imageIndex].toString().trim()
          : '';

      products.add({
        'name': name,
        'text': name,
        'category': category,
        'price': price,
        'description': description,
        'image': '',
        'imageSearchLink': imageSearchLink,
      });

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

    // STEP 2: Read existing products to avoid duplicates
    // when importing the same CSV again.

    final existingProducts = <String, Map<String, DocumentReference>>{};

    for (final category in categories) {
      final snapshot = await _db.collection(category).get();

      final existing = <String, DocumentReference>{};

      for (final doc in snapshot.docs) {
        final data = doc.data();
        final existingName =
        (data['name'] ?? data['text'] ?? '').toString().trim();

        if (existingName.isNotEmpty) {
          existing[existingName.toLowerCase()] = doc.reference;
        }
      }

      existingProducts[category] = existing;
    }

    // STEP 3: Upload products in batches.

    int imported = 0;

    for (int start = 0; start < products.length; start += 450) {
      final batch = _db.batch();

      final end =
      (start + 450 < products.length) ? start + 450 : products.length;

      for (int i = start; i < end; i++) {
        final product = products[i];

        final category = product['category']!;
        final name = product['name']!;

        final existingRef = existingProducts[category]![name.toLowerCase()];

        final docRef = existingRef ?? _db.collection(category).doc();

        // Remember it so a duplicate name later in the same CSV
        // updates this document instead of creating another one.
        existingProducts[category]![name.toLowerCase()] = docRef;

        final data = <String, dynamic>{
          'name': name,
          'text': name,
          'price': product['price'],
          'description': product['description'],
          'imageSearchLink': product['imageSearchLink'],
          'updatedAt': FieldValue.serverTimestamp(),
        };

        if (existingRef == null) {
          data['image'] = '';
          data['createdAt'] = FieldValue.serverTimestamp();
        }

        batch.set(docRef, data, SetOptions(merge: true));

        imported++;
      }

      await batch.commit();
    }

    return imported;
  }
}