import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../services/product_service.dart';

// Darker orange for text on light backgrounds.
const Color _orangeDark = Color(0xFFC25E00);

/// In stock (N) / Low stock (N, min M) / Out of stock / Stock not set
class StockBadge extends StatelessWidget {
  const StockBadge({
    super.key,
    required this.stock,
    required this.minStock,
    required this.available,
  });

  /// null = stock not set
  final int? stock;
  final int minStock;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final int? current = stock;

    final String label;
    final Color background;
    final Color foreground;
    final IconData icon;

    if (current == null) {
      label = 'Stock not set';
      background = AppColors.background;
      foreground = AppColors.mutedText;
      icon = Icons.help_outline_rounded;
    } else if (current <= 0 || !available) {
      label = 'Out of stock';
      background = AppColors.orange;
      foreground = Colors.white;
      icon = Icons.remove_shopping_cart_outlined;
    } else if (current <= minStock) {
      label = 'Low stock: $current (min $minStock)';
      background = AppColors.orange.withValues(alpha: 0.16);
      foreground = _orangeDark;
      icon = Icons.warning_amber_rounded;
    } else {
      label = 'In stock: $current';
      background = AppColors.softGreen;
      foreground = AppColors.deepGreen;
      icon = Icons.inventory_2_outlined;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: foreground),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Update stock dialog ─────────────────────────

/// Add / reduce / set the stock of one product. Pops with a success message.
class StockDialog extends StatefulWidget {
  const StockDialog({
    super.key,
    required this.service,
    required this.reference,
    required this.name,
    required this.current,
    required this.minStock,
  });

  final ProductService service;
  final DocumentReference<Map<String, dynamic>> reference;
  final String name;

  /// null = stock not set yet
  final int? current;

  /// The product's minimum stock (its own, or the default).
  final int minStock;

  @override
  State<StockDialog> createState() => _StockDialogState();
}

class _StockDialogState extends State<StockDialog> {
  final TextEditingController _amount = TextEditingController();

  late StockMode _mode;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // With no stock set yet, the only sensible choice is to set a number.
    _mode = widget.current == null ? StockMode.set : StockMode.add;
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int? get _entered => int.tryParse(_amount.text.trim());

  /// The stock after this change, or null while the number is not valid.
  int? get _preview {
    final int? n = _entered;
    if (n == null) return null;

    final int? current = widget.current;

    switch (_mode) {
      case StockMode.add:
        return (current ?? 0) + n;
      case StockMode.reduce:
        return current == null ? null : current - n;
      case StockMode.set:
        return n;
    }
  }

  String? _validate() {
    final String text = _amount.text.trim();

    if (text.isEmpty) return 'Enter a number';

    final int? n = int.tryParse(text);
    if (n == null) return 'Numbers only';
    if (n < 0) return 'Cannot be negative';
    if (n > ProductService.maxStock) {
      return 'Maximum is ${ProductService.maxStock}';
    }
    if (_mode != StockMode.set && n == 0) return 'Enter more than zero';

    if (_mode == StockMode.reduce) {
      final int current = widget.current ?? 0;
      if (n > current) return 'Only $current in stock';
    }

    return null;
  }

  Future<void> _submit() async {
    final String? problem = _validate();

    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final int newStock = await widget.service.updateStock(
        reference: widget.reference,
        mode: _mode,
        amount: _entered!,
      );

      if (!mounted) return;

      final String message;

      if (newStock <= 0) {
        message = '${widget.name} is now out of stock';
      } else if (newStock <= widget.minStock) {
        message = 'Stock updated: ${widget.name} now has $newStock '
            '(low stock, minimum ${widget.minStock})';
      } else {
        message = 'Stock updated: ${widget.name} now has $newStock';
      }

      Navigator.pop(context, message);
    } on StockUpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not update the stock. Please try again.';
      });
    }
  }

  Widget _modeChip(StockMode mode, String label) {
    final bool selected = _mode == mode;

    return ChoiceChip(
      label: Text(
        label,
        style: GoogleFonts.poppins(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: selected ? Colors.white : AppColors.darkText,
        ),
      ),
      selected: selected,
      selectedColor: AppColors.green,
      backgroundColor: AppColors.background,
      showCheckmark: false,
      side: BorderSide(color: selected ? AppColors.green : AppColors.border),
      onSelected: _busy
          ? null
          : (_) => setState(() {
        _mode = mode;
        _error = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int? current = widget.current;
    final int? preview = _preview;

    final OutlineInputBorder border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.border),
    );

    String previewText;
    if (preview == null) {
      previewText = 'New stock: -';
    } else if (preview < 0) {
      previewText = 'Not possible: stock cannot go below zero';
    } else if (preview == 0) {
      previewText = 'New stock will be 0 (out of stock)';
    } else if (preview <= widget.minStock) {
      previewText = 'New stock will be $preview (low stock)';
    } else {
      previewText = 'New stock will be $preview';
    }

    final bool warn =
        preview != null && (preview < 0 || preview <= widget.minStock);

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Update stock',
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
              widget.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.darkText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              current == null
                  ? 'Stock is not set yet'
                  : 'Current stock: $current  •  Minimum: ${widget.minStock}',
              style: GoogleFonts.poppins(
                fontSize: 12.5,
                color: AppColors.mutedText,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (current != null) _modeChip(StockMode.add, 'Add stock'),
                if (current != null) _modeChip(StockMode.reduce, 'Reduce'),
                _modeChip(StockMode.set, 'Set exact'),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _amount,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 6,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
              style: GoogleFonts.poppins(fontSize: 14),
              decoration: InputDecoration(
                labelText: switch (_mode) {
                  StockMode.add => 'Units to add',
                  StockMode.reduce => 'Units to remove',
                  StockMode.set => 'New stock',
                },
                errorText: _error,
                counterText: '',
                filled: true,
                fillColor: AppColors.background,
                border: border,
                enabledBorder: border,
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide:
                  const BorderSide(color: AppColors.green, width: 1.4),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              previewText,
              style: GoogleFonts.poppins(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: warn ? _orangeDark : AppColors.deepGreen,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.green,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _busy ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.green,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: _busy
              ? const SizedBox(
            height: 18,
            width: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: Colors.white,
            ),
          )
              : Text(
            'Update',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Minimum stock dialog ─────────────────────────

/// Sets the minimum stock of one product. Pops with a success message.
class MinStockDialog extends StatefulWidget {
  const MinStockDialog({
    super.key,
    required this.service,
    required this.reference,
    required this.name,
    required this.currentMin,
    required this.isCustom,
  });

  final ProductService service;
  final DocumentReference<Map<String, dynamic>> reference;
  final String name;

  /// The minimum in use now (its own, or the default).
  final int currentMin;

  /// true when the product has its own minimum.
  final bool isCustom;

  @override
  State<MinStockDialog> createState() => _MinStockDialogState();
}

class _MinStockDialogState extends State<MinStockDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.isCustom ? '${widget.currentMin}' : '',
  );

  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save({required bool useDefault}) async {
    int? value;

    if (!useDefault) {
      final String text = _controller.text.trim();
      value = int.tryParse(text);

      if (text.isEmpty || value == null) {
        setState(() => _error = 'Enter a number');
        return;
      }

      if (value > ProductService.maxStock) {
        setState(() => _error = 'Maximum is ${ProductService.maxStock}');
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await widget.service.setMinStock(
        reference: widget.reference,
        minStock: value,
      );

      if (!mounted) return;

      Navigator.pop(
        context,
        useDefault
            ? '${widget.name} now uses the default minimum '
            '(${StockPolicy.defaultMinStock})'
            : 'Minimum stock for ${widget.name} set to $value',
      );
    } on StockUpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not save. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final OutlineInputBorder border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.border),
    );

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Minimum stock',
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
              widget.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.darkText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'You get a low-stock alert when the stock reaches this number '
                  'or less. Default: ${StockPolicy.defaultMinStock}.',
              style: GoogleFonts.poppins(
                fontSize: 12.5,
                height: 1.4,
                color: AppColors.mutedText,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 6,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(useDefault: false),
              style: GoogleFonts.poppins(fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Minimum stock (units)',
                errorText: _error,
                counterText: '',
                filled: true,
                fillColor: AppColors.background,
                border: border,
                enabledBorder: border,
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
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.w600,
              color: AppColors.mutedText,
            ),
          ),
        ),
        if (widget.isCustom)
          TextButton(
            onPressed: _busy ? null : () => _save(useDefault: true),
            child: Text(
              'Use default',
              style: GoogleFonts.poppins(
                fontWeight: FontWeight.w600,
                color: AppColors.green,
              ),
            ),
          ),
        ElevatedButton(
          onPressed: _busy ? null : () => _save(useDefault: false),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.green,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: _busy
              ? const SizedBox(
            height: 18,
            width: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: Colors.white,
            ),
          )
              : Text(
            'Save',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}