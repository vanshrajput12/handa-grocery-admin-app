import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';

/// Names that would clash with other Firestore collections.
const _reserved = {'users', 'categories'};

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key});

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  final _db = FirebaseFirestore.instance;

  late final Stream<List<String>> _stream;

  /// Product counts are cached so they do not reload on every rebuild.
  final Map<String, Future<int>> _counts = {};

  @override
  void initState() {
    super.initState();
    _stream = _db.collection('categories').snapshots().map((snap) {
      final names = snap.docs.map((d) => d.id).toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return names;
    });
  }

  Future<int> _countFor(String name) {
    return _counts.putIfAbsent(
      name,
          () => _db
          .collection(name)
          .count()
          .get()
          .then((s) => s.count ?? 0)
          .catchError((_) => -1),
    );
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

  // ───────────── Add ─────────────

  Future<void> _add(List<String> existing) async {
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 580),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _AddCategorySheet(existing: existing),
    );
    if (name == null || !mounted) return;

    try {
      await _db.collection('categories').doc(name).set({
        'name': name,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) _toast('Category "$name" added');
    } catch (e) {
      if (mounted) _toast('Could not add category: $e', error: true);
    }
  }

  // ───────────── Delete ─────────────

  Future<void> _delete(String name) async {
    int count;
    try {
      count = (await _db.collection(name).count().get()).count ?? 0;
    } catch (_) {
      count = 0;
    }
    if (!mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete category?'),
        content: Text(
          count == 0
              ? '"$name" is empty and will be removed.'
              : '"$name" has $count product${count == 1 ? '' : 's'}. '
              'They will be deleted from the store and the customer app '
              'too. This cannot be undone.',
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.mutedText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              minimumSize: const Size(100, 42),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    try {
      // Delete every product first, then the category itself.
      final products = await _db.collection(name).get();
      for (var i = 0; i < products.docs.length; i += 450) {
        final batch = _db.batch();
        for (final d in products.docs.skip(i).take(450)) {
          batch.delete(d.reference);
        }
        await batch.commit();
      }
      await _db.collection('categories').doc(name).delete();
      _counts.remove(name);
      if (mounted) _toast('Category "$name" deleted');
    } catch (e) {
      if (mounted) _toast('Could not delete: $e', error: true);
    }
  }

  // ───────────── Build ─────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<String>>(
      stream: _stream,
      builder: (context, snap) {
        final categories = snap.data ?? const <String>[];

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Header(onAdd: () => _add(categories)),
              const SizedBox(height: 18),
              Expanded(child: _body(snap, categories)),
            ],
          ),
        );
      },
    );
  }

  Widget _body(AsyncSnapshot<List<String>> snap, List<String> categories) {
    if (snap.hasError) {
      return _Message(
        icon: Icons.error_outline_rounded,
        title: 'Unable to load categories',
        subtitle: '${snap.error}',
        color: AppColors.error,
      );
    }
    if (!snap.hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    if (categories.isEmpty) {
      return const _Message(
        icon: Icons.category_outlined,
        title: 'No categories yet',
        subtitle: 'Tap "Add" to create the first one.',
        color: AppColors.green,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${categories.length} categor${categories.length == 1 ? 'y' : 'ies'}',
          style: GoogleFonts.poppins(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: AppColors.mutedText,
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.only(bottom: 28),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 560,
              mainAxisExtent: 88,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: categories.length,
            itemBuilder: (context, i) {
              final name = categories[i];
              return _CategoryCard(
                name: name,
                count: _countFor(name),
                onDelete: () => _delete(name),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Header ─────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.onAdd});
  final VoidCallback onAdd;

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
                  'Categories',
                  style: GoogleFonts.poppins(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Organise your store items',
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Add'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.orange,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 46),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Category card ─────────────────────────

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.name,
    required this.count,
    required this.onDelete,
  });

  final String name;
  final Future<int> count;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
      child: Row(
        children: [
          Container(
            height: 52,
            width: 52,
            decoration: BoxDecoration(
              gradient: AppColors.brandGradient,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.category_rounded,
                color: Colors.white, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.darkText,
                  ),
                ),
                FutureBuilder<int>(
                  future: count,
                  builder: (context, snap) {
                    final n = snap.data;
                    final text = n == null
                        ? 'Counting…'
                        : n < 0
                        ? 'Products unavailable'
                        : '$n product${n == 1 ? '' : 's'}';
                    return Text(
                      text,
                      style: GoogleFonts.poppins(
                        fontSize: 12,
                        color: AppColors.mutedText,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Tooltip(
            message: 'Delete',
            child: Material(
              color: AppColors.background,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onDelete,
                child: const SizedBox(
                  height: 38,
                  width: 38,
                  child: Icon(Icons.delete_outline_rounded,
                      size: 19, color: AppColors.mutedText),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Empty / error message ─────────────────────────

class _Message extends StatelessWidget {
  const _Message({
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
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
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
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.darkText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 12.5,
                color: AppColors.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Add category sheet ─────────────────────────

class _AddCategorySheet extends StatefulWidget {
  const _AddCategorySheet({required this.existing});
  final List<String> existing;

  @override
  State<_AddCategorySheet> createState() => _AddCategorySheetState();
}

class _AddCategorySheetState extends State<_AddCategorySheet> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _validate(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Enter a category name';
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9 _-]*$').hasMatch(t)) {
      return 'Use letters, numbers, spaces, - or _';
    }
    if (_reserved.contains(t.toLowerCase())) {
      return 'That name is reserved';
    }
    if (widget.existing.any((c) => c.toLowerCase() == t.toLowerCase())) {
      return 'This category already exists';
    }
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, _name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
      EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  height: 4,
                  width: 44,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Add category',
                style: GoogleFonts.poppins(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.darkText,
                ),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                validator: _validate,
                decoration: InputDecoration(
                  labelText: 'Category name',
                  hintText: 'e.g. Bakery',
                  prefixIcon:
                  const Icon(Icons.category_outlined, size: 20),
                  labelStyle: GoogleFonts.poppins(fontSize: 13),
                  filled: true,
                  fillColor: AppColors.background,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: _submit,
                      child: const Text('Add category'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}