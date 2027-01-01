import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../services/product_service.dart';
import 'stock_widgets.dart';

enum _AlertFilter { all, out, low }

class _AlertItem {
  const _AlertItem({
    required this.reference,
    required this.name,
    required this.category,
    required this.image,
    required this.stock,
    required this.minStock,
    required this.isCustomMin,
    required this.level,
  });

  final DocumentReference<Map<String, dynamic>> reference;
  final String name;
  final String category;
  final String image;
  final int stock;
  final int minStock;
  final bool isCustomMin;
  final StockLevel level;
}

/// Every product that is low on stock or out of stock, live.
class StockAlertsPage extends StatefulWidget {
  const StockAlertsPage({super.key});

  @override
  State<StockAlertsPage> createState() => _StockAlertsPageState();
}

class _StockAlertsPageState extends State<StockAlertsPage> {
  final ProductService _service = ProductService();

  late Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _stream;
  _AlertFilter _filter = _AlertFilter.all;

  @override
  void initState() {
    super.initState();
    _stream = _service.watchAllProductDocs();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.deepGreen,
        ),
      );
  }

  Future<void> _updateStock(_AlertItem item) async {
    final String? message = await showDialog<String>(
      context: context,
      builder: (_) => StockDialog(
        service: _service,
        reference: item.reference,
        name: item.name,
        current: item.stock,
        minStock: item.minStock,
      ),
    );

    if (message != null && mounted) _toast(message);
  }

  Future<void> _setMinimum(_AlertItem item) async {
    final String? message = await showDialog<String>(
      context: context,
      builder: (_) => MinStockDialog(
        service: _service,
        reference: item.reference,
        name: item.name,
        currentMin: item.minStock,
        isCustom: item.isCustomMin,
      ),
    );

    if (message != null && mounted) _toast(message);
  }

  List<_AlertItem> _itemsFrom(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final List<_AlertItem> items = [];

    for (final doc in docs) {
      final Map<String, dynamic> data = doc.data();
      final StockLevel level = StockPolicy.levelOf(data);

      if (level != StockLevel.low && level != StockLevel.out) continue;

      items.add(
        _AlertItem(
          reference: doc.reference,
          name: (data['name'] ?? data['text'] ?? 'Product').toString(),
          category: doc.reference.parent.id,
          image: (data['image'] ?? '').toString(),
          stock: StockPolicy.stockOf(data) ?? 0,
          minStock: StockPolicy.minOf(data),
          isCustomMin: StockPolicy.hasCustomMin(data),
          level: level,
        ),
      );
    }

    // Out of stock first, then the lowest stock first.
    items.sort((a, b) {
      if (a.level != b.level) return a.level == StockLevel.out ? -1 : 1;

      final int byStock = a.stock.compareTo(b.stock);
      if (byStock != 0) return byStock;

      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return items;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
          stream: _stream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Column(
                children: [
                  _header(outCount: 0, lowCount: 0),
                  Expanded(
                    child: _Message(
                      icon: Icons.error_outline_rounded,
                      title: 'Unable to load stock',
                      subtitle: '${snapshot.error}',
                      color: AppColors.error,
                      onRetry: () => setState(() {
                        _stream = _service.watchAllProductDocs();
                      }),
                    ),
                  ),
                ],
              );
            }

            if (!snapshot.hasData) {
              return Column(
                children: [
                  _header(outCount: 0, lowCount: 0),
                  const Expanded(
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ],
              );
            }

            final List<_AlertItem> all = _itemsFrom(snapshot.data!);
            final int outCount =
                all.where((i) => i.level == StockLevel.out).length;
            final int lowCount = all.length - outCount;

            final List<_AlertItem> visible = all.where((item) {
              switch (_filter) {
                case _AlertFilter.all:
                  return true;
                case _AlertFilter.out:
                  return item.level == StockLevel.out;
                case _AlertFilter.low:
                  return item.level == StockLevel.low;
              }
            }).toList();

            return Column(
              children: [
                _header(outCount: outCount, lowCount: lowCount),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _chip(_AlertFilter.all, 'All', all.length),
                        _chip(_AlertFilter.out, 'Out of stock', outCount),
                        _chip(_AlertFilter.low, 'Low stock', lowCount),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: visible.isEmpty
                      ? _Message(
                    icon: Icons.check_circle_outline_rounded,
                    title: all.isEmpty
                        ? 'Everything is well stocked'
                        : 'Nothing here',
                    subtitle: all.isEmpty
                        ? 'No product is low or out of stock right now.'
                        : 'No products under this filter.',
                    color: AppColors.green,
                  )
                      : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                    itemCount: visible.length,
                    separatorBuilder: (_, __) =>
                    const SizedBox(height: 14),
                    itemBuilder: (context, index) =>
                        _card(visible[index]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header({required int outCount, required int lowCount}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 18, 20, 18),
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
            IconButton(
              tooltip: 'Back',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Stock alerts',
                    style: GoogleFonts.poppins(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    'Products that need restocking',
                    style: GoogleFonts.poppins(
                      fontSize: 12.5,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
            _pill(Icons.remove_shopping_cart_outlined, '$outCount out'),
            const SizedBox(width: 8),
            _pill(Icons.warning_amber_rounded, '$lowCount low'),
          ],
        ),
      ),
    );
  }

  Widget _pill(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            text,
            style: GoogleFonts.poppins(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(_AlertFilter filter, String label, int count) {
    final bool selected = _filter == filter;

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
              color: selected ? AppColors.green : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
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
                      : AppColors.softGreen,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppColors.deepGreen,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(_AlertItem item) {
    return Container(
      padding: const EdgeInsets.all(14),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Thumb(url: item.image, size: 76),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.darkText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.category,
                  style: GoogleFonts.poppins(
                    fontSize: 11.5,
                    color: AppColors.mutedText,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Available: ${item.stock}   •   Minimum: ${item.minStock}'
                      '${item.isCustomMin ? '' : ' (default)'}',
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.darkText,
                  ),
                ),
                const SizedBox(height: 8),
                StockBadge(
                  stock: item.stock,
                  minStock: item.minStock,
                  available: item.level != StockLevel.out,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () => _updateStock(item),
                      icon: const Icon(Icons.add_box_outlined, size: 18),
                      label: Text(
                        'Update stock',
                        style: GoogleFonts.poppins(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.green,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setMinimum(item),
                      child: Text(
                        'Set minimum',
                        style: GoogleFonts.poppins(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.green,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.url, required this.size});

  final String url;
  final double size;

  Widget _placeholder() => Container(
    color: AppColors.softGreen,
    child: const Center(
      child: Icon(Icons.image_outlined, color: AppColors.green, size: 26),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: size,
        width: size,
        child: url.startsWith('http')
            ? Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholder(),
        )
            : _placeholder(),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback? onRetry;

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
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}