import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/menu_item_model.dart';
import '../../providers/cart_provider.dart';
import '../../services/menu_crud_service.dart';

Future<void> showMenuCustomizationSheet({
  required BuildContext context,
  required dynamic menuItem, // MenuItemModel or Map
  required List optionGroups,
  required Function(double finalUnitPrice, int qty, String chosenSummary) onConfirmAddToCart,
}) async {
  final double basePrice = (menuItem is Map)
      ? ((menuItem['price'] as num?)?.toDouble() ?? 0.0)
      : (menuItem.price as double);
  final String foodName = (menuItem is Map)
      ? (menuItem['food_name'] ?? '').toString()
      : menuItem.foodName;

  // Map<groupId, int> for 'variant' (single radio index)
  final Map<String, int> selectedVariants = {};
  // Map<groupId, Set<int>> for 'addon' (multi-select checkbox indexes)
  final Map<String, Set<int>> selectedAddons = {};
  int quantity = 1;

  // Pre-select the first option on required Variants by default
  for (final g in optionGroups) {
    final gId = g['group_id'].toString();
    final List opts = (g['options'] as List?) ?? [];
    if (g['group_type'] == 'variant' && opts.isNotEmpty) {
      selectedVariants[gId] = 0;
    } else {
      selectedAddons[gId] = {};
    }
  }

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          // Live price calculation
          double extrasPerUnit = 0.0;
          final List summaryParts = [];

          for (final g in optionGroups) {
            final gId = g['group_id'].toString();
            final List opts = (g['options'] as List?) ?? [];

            if (g['group_type'] == 'variant') {
              final chosenIdx = selectedVariants[gId];
              if (chosenIdx != null && chosenIdx < opts.length) {
                final opt = opts[chosenIdx];
                final p = (opt['price'] as num?)?.toDouble() ?? 0.0;
                extrasPerUnit += p;
                summaryParts.add(p > 0
                    ? '${opt['name']} (+RM ${p.toStringAsFixed(2)})'
                    : '${opt['name']}');
              }
            } else {
              final chosenSet = selectedAddons[gId] ?? {};
              for (final idx in chosenSet) {
                if (idx < opts.length) {
                  final opt = opts[idx];
                  final p = (opt['price'] as num?)?.toDouble() ?? 0.0;
                  extrasPerUnit += p;
                  summaryParts.add(p > 0
                      ? '${opt['name']} (+RM ${p.toStringAsFixed(2)})'
                      : '${opt['name']}');
                }
              }
            }
          }

          final double unitPrice = basePrice + extrasPerUnit;
          final double grandTotal = unitPrice * quantity;

          // Check all required 'variant' groups have 1 selection
          final bool allRequiredSelected = optionGroups.every((g) {
            if (g['group_type'] != 'variant') return true;
            return selectedVariants[g['group_id'].toString()] != null;
          });

          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.82,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    foodName,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Base Price: RM ${basePrice.toStringAsFixed(2)}',
                    style: const TextStyle(color: Colors.black54),
                  ),
                  const Divider(height: 20),

                  // Scrollable Variants & Add-On Groups
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: optionGroups.map((g) {
                          final gId = g['group_id'].toString();
                          final bool isVariant = g['group_type'] == 'variant';
                          final List opts = (g['options'] as List?) ?? [];

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    g['group_name'].toString(),
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isVariant
                                          ? Colors.red.shade50
                                          : Colors.grey.shade200,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      isVariant ? 'Required • Pick 1' : 'Optional',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: isVariant
                                            ? Colors.red.shade700
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ...opts.asMap().entries.map((entry) {
                                final idx = entry.key;
                                final opt = entry.value;
                                final p =
                                    (opt['price'] as num?)?.toDouble() ?? 0.0;
                                final priceLabel = p == 0
                                    ? 'Free'
                                    : '+ RM ${p.toStringAsFixed(2)}';

                                if (isVariant) {
                                  return RadioListTile<int>(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    activeColor: const Color(0xFFFF6B00),
                                    value: idx,
                                    groupValue: selectedVariants[gId],
                                    title: Text(opt['name'].toString()),
                                    secondary: Text(priceLabel),
                                    onChanged: (val) {
                                      setSheetState(
                                              () => selectedVariants[gId] = val!);
                                    },
                                  );
                                } else {
                                  final set = selectedAddons[gId] ?? {};
                                  return CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    activeColor: const Color(0xFFFF6B00),
                                    value: set.contains(idx),
                                    title: Text(opt['name'].toString()),
                                    secondary: Text(priceLabel),
                                    onChanged: (checked) {
                                      setSheetState(() {
                                        if (checked == true) {
                                          set.add(idx);
                                        } else {
                                          set.remove(idx);
                                        }
                                        selectedAddons[gId] = set;
                                      });
                                    },
                                  );
                                }
                              }),
                              const Divider(),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),

                  // Quantity Selector + Live Calculated Total Button
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: quantity > 1
                            ? () => setSheetState(() => quantity--)
                            : null,
                      ),
                      Text(
                        '$quantity',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: () => setSheetState(() => quantity++),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFF6B00),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: !allRequiredSelected
                              ? null
                              : () {
                            Navigator.pop(ctx);
                            onConfirmAddToCart(
                              unitPrice,
                              quantity,
                              summaryParts.join(', '),
                            );
                          },
                          child: Text(
                            'Add to Cart • RM ${grandTotal.toStringAsFixed(2)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}