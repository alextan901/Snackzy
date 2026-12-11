import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../providers/auth_provider.dart';
import '../../services/customer_service.dart';
import '../../services/menu_crud_service.dart';
import '../../services/recommendation_engine.dart';
import '../../services/stripe_service.dart';
import '../auth/auth_screen.dart';
import '../owner/restaurant_owner_screen.dart';
import 'order_tracking_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final CustomerService _customerService = CustomerService();
  final MenuCrudService _menuCrudService = MenuCrudService();
  final RecommendationEngine _recommendationEngine = RecommendationEngine();
  final ImagePicker _picker = ImagePicker();

  bool _isLoading = true;
  List _allRestaurants = [];
  List _recommendedRestaurants = [];
  List _savedAddresses = [];
  String _selectedCuisine = 'All';
  String? _avatarUrl;
  int _activeAddressIndex = 0;
  double? _customerLat;
  double? _customerLng;

  // Cart state: list of {menu_id, restaurant_id, restaurant_name, food_name, price, quantity, selected_addons}
  final List _cart = [];

  final List<String> _cuisineOptions = [
    'All',
    'Malay Food',
    'Chinese Food',
    'Indian Food',
    'Fast Food',
  ];

  static const List<String> _malaysiaStates = [
    'Kuala Lumpur',
    'Selangor',
    'Penang',
    'Johor',
    'Perak',
    'Negeri Sembilan',
    'Melaka',
    'Pahang',
    'Kedah',
    'Kelantan',
    'Terengganu',
    'Perlis',
    'Sabah',
    'Sarawak',
    'Putrajaya',
    'Labuan',
  ];

  @override
  void initState() {
    super.initState();
    _loadCustomerHome();
  }


  Future<void> _loadCustomerHome() async {
    setState(() => _isLoading = true);
    final user = context.read<AuthProvider>().currentUser;

    try {
      if (user != null) {
        final profile = await Supabase.instance.client
            .from('users')
            .select('profile_image_url, saved_addresses')
            .eq('user_id', user.userId)
            .maybeSingle();

        _avatarUrl = profile?['profile_image_url'] as String?;
        final rawAddresses = (profile?['saved_addresses'] as List?) ?? [];
        _savedAddresses = rawAddresses
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        await _updateActiveAddressCoordinates();
      }

      final restaurants = await _customerService.getRestaurantsWithMenus();
      List ranked = restaurants;

      if (user != null && restaurants.isNotEmpty) {
        ranked = await _recommendationEngine.getHybridRecommendations(
          userId: user.userId,
          allRestaurants: restaurants,
          preferredCuisine: _selectedCuisine,
        );
      }

      if (mounted) {
        setState(() {
          _allRestaurants = restaurants;
          _recommendedRestaurants = ranked;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _updateActiveAddressCoordinates() async {
    if (_savedAddresses.isEmpty) {
      if (mounted) {
        setState(() {
          _customerLat = null;
          _customerLng = null;
        });
      }
      return;
    }

    if (_activeAddressIndex >= _savedAddresses.length) {
      _activeAddressIndex = 0;
    }

    final addr =
    (_savedAddresses[_activeAddressIndex]['address'] ?? '').toString();
    final coords = await _customerService.getAddressCoordinates(addr);
    if (mounted) {
      setState(() {
        _customerLat = (coords?['lat'] as num?)?.toDouble();
        _customerLng = (coords?['lng'] as num?)?.toDouble();
      });
    }
  }

  Future<void> _onCuisineSelected(String cuisine) async {
    setState(() => _selectedCuisine = cuisine);
    final user = context.read<AuthProvider>().currentUser;
    if (user == null || _allRestaurants.isEmpty) return;

    try {
      final ranked = await _recommendationEngine.getHybridRecommendations(
        userId: user.userId,
        allRestaurants: _allRestaurants,
        preferredCuisine: cuisine,
      );
      if (mounted) {
        setState(() => _recommendedRestaurants = ranked);
      }
    } catch (_) {}
  }

  int get _totalCartItems {
    int count = 0;
    for (final item in _cart) {
      count += (item['quantity'] as int);
    }
    return count;
  }

  double get _cartSubtotal {
    double sum = 0;
    for (final item in _cart) {
      sum += (item['price'] as double) * (item['quantity'] as int);
    }
    return sum;
  }

  // ==========================================================
  // CHECK FOR VARIANTS & ADD-ONS BEFORE ADDING TO CART
  // ==========================================================
  Future<void> _handleAddButtonTap(
      dynamic restaurant,
      dynamic menuItem, {
        VoidCallback? onSheetUpdated,
      }) async {
    final menuId = menuItem['menu_id'].toString();
    final groups = await _menuCrudService.getGroupsForMenuItem(menuId);

    if (!mounted) return;

    if (groups.isEmpty) {
      _addToCart(restaurant, menuItem, onSheetUpdated: onSheetUpdated);
    } else {
      await _showVariantAndAddonSheet(
        restaurant: restaurant,
        menuItem: menuItem,
        optionGroups: groups,
        onSheetUpdated: onSheetUpdated,
      );
    }
  }

  Future<void> _showVariantAndAddonSheet({
    required dynamic restaurant,
    required dynamic menuItem,
    required List optionGroups,
    VoidCallback? onSheetUpdated,
  }) async {
    const primaryOrange = Color(0xFFFF6B00);
    final double basePrice = (menuItem['price'] as num?)?.toDouble() ?? 0.0;
    final String foodName = (menuItem['food_name'] ?? '').toString();

    final Map<String, int> selectedVariants = {};
    final Map<String, Set<int>> selectedAddons = {};
    int quantity = 1;

    for (final g in optionGroups) {
      final gId = g['group_id'].toString();
      final List opts = (g['options'] as List?) ?? [];
      if (g['group_type'] == 'variant' && opts.isNotEmpty) {
        selectedVariants[gId] = 0;
      } else {
        selectedAddons[gId] = <int>{};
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
          builder: (ctx, setModalState) {
            double extrasPerUnit = 0.0;
            final List<String> summaryParts = [];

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
                final chosenSet = selectedAddons[gId] ?? <int>{};
                final sortedIndexes = chosenSet.toList()..sort();
                for (final idx in sortedIndexes) {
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            foodName,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    Text(
                      'Base Price: RM ${basePrice.toStringAsFixed(2)}',
                      style: const TextStyle(color: Colors.black54),
                    ),
                    const Divider(height: 20),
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
                                        isVariant
                                            ? 'Required • Pick 1'
                                            : 'Optional',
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
                                      activeColor: primaryOrange,
                                      value: idx,
                                      groupValue: selectedVariants[gId],
                                      title: Text(opt['name'].toString()),
                                      secondary: Text(priceLabel),
                                      onChanged: (val) {
                                        setModalState(
                                                () => selectedVariants[gId] = val!);
                                      },
                                    );
                                  } else {
                                    final set = selectedAddons[gId] ?? <int>{};
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      activeColor: primaryOrange,
                                      value: set.contains(idx),
                                      title: Text(opt['name'].toString()),
                                      secondary: Text(priceLabel),
                                      onChanged: (checked) {
                                        setModalState(() {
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
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: quantity > 1
                              ? () => setModalState(() => quantity--)
                              : null,
                        ),
                        Text(
                          '$quantity',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () => setModalState(() => quantity++),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryOrange,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: !allRequiredSelected
                                ? null
                                : () {
                              Navigator.pop(ctx);
                              _addToCart(
                                restaurant,
                                menuItem,
                                customPrice: unitPrice,
                                quantity: quantity,
                                selectedAddons: summaryParts.join(', '),
                                onSheetUpdated: onSheetUpdated,
                              );
                            },
                            child: Text(
                              'Add to Cart • RM ${grandTotal.toStringAsFixed(2)}',
                              style:
                              const TextStyle(fontWeight: FontWeight.bold),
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

  void _addToCart(
      dynamic restaurant,
      dynamic menuItem, {
        double? customPrice,
        int quantity = 1,
        String selectedAddons = '',
        VoidCallback? onSheetUpdated,
      }) {
    final restId = restaurant['restaurant_id'].toString();
    final restName = restaurant['restaurant_name'].toString();

    if (_cart.isNotEmpty && _cart.first['restaurant_id'] != restId) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Start New Cart?'),
          content: Text(
            'Your cart currently has items from ${_cart.first['restaurant_name']}. Replace cart with items from $restName?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF6B00),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(ctx);
                setState(() {
                  _cart.clear();
                  _insertOrIncrementCartItem(
                    restId,
                    restName,
                    menuItem,
                    customPrice: customPrice,
                    quantity: quantity,
                    selectedAddons: selectedAddons,
                  );
                });
                onSheetUpdated?.call();
              },
              child: const Text('Replace Cart'),
            ),
          ],
        ),
      );
      return;
    }

    setState(() {
      _insertOrIncrementCartItem(
        restId,
        restName,
        menuItem,
        customPrice: customPrice,
        quantity: quantity,
        selectedAddons: selectedAddons,
      );
    });
    onSheetUpdated?.call();

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added ${menuItem['food_name']} to cart'),
        duration: const Duration(seconds: 1),
        backgroundColor: const Color(0xFFFF6B00),
      ),
    );
  }

  void _insertOrIncrementCartItem(
      String restId,
      String restName,
      dynamic menuItem, {
        double? customPrice,
        int quantity = 1,
        String selectedAddons = '',
      }) {
    final menuId = menuItem['menu_id'].toString();
    final finalPrice = customPrice ?? (menuItem['price'] as num).toDouble();

    final idx = _cart.indexWhere((c) =>
    c['menu_id'] == menuId &&
        (c['selected_addons'] ?? '') == selectedAddons);

    if (idx >= 0) {
      _cart[idx]['quantity'] = (_cart[idx]['quantity'] as int) + quantity;
    } else {
      _cart.add({
        'menu_id': menuId,
        'restaurant_id': restId,
        'restaurant_name': restName,
        'food_name': menuItem['food_name'],
        'price': finalPrice,
        'quantity': quantity,
        'selected_addons': selectedAddons,
      });
    }
  }

  // ==========================================================
  // 1. TOP 10 RANKING SHEET (MAX 5.0 STARS)
  // ==========================================================
  void _openTop10RankingSheet() {
    final top10 = _customerService.getTop10Restaurants(_allRestaurants);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          maxChildSize: 0.92,
          builder: (_, scrollCtrl) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.emoji_events,
                          color: Color(0xFFFF6B00), size: 28),
                      SizedBox(width: 8),
                      Text(
                        'Top 10 Ranking Restaurants',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Ranked by verified customer ratings (Max 5.0 ★)',
                    style: TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: top10.isEmpty
                        ? const Center(
                        child: Text('No restaurants available yet.'))
                        : ListView.builder(
                      controller: scrollCtrl,
                      itemCount: top10.length,
                      itemBuilder: (_, index) {
                        final rest = top10[index];
                        final rating =
                            (rest['rating'] as num?)?.toDouble() ?? 4.5;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: index < 3
                                  ? const Color(0xFFFF6B00)
                                  : Colors.grey.shade300,
                              foregroundColor: index < 3
                                  ? Colors.white
                                  : Colors.black87,
                              child: Text(
                                '#${index + 1}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            title: Text(
                              rest['restaurant_name'] ?? 'Restaurant',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold),
                            ),
                            subtitle: Text(
                              rest['address'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade100,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.star,
                                      color: Colors.amber, size: 16),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${rating.toStringAsFixed(1)} / 5.0',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              _openRestaurantMenuSheet(rest);
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ==========================================================
  // 2. CUSTOMER PROFILE SHEET (AVATAR + DETAILS + SAVED ADDRESSES)
  // ==========================================================
  void _openCustomerProfileSheet() {
    final authProvider = context.read<AuthProvider>();
    final user = authProvider.currentUser!;

    final nameCtrl = TextEditingController(text: user.name);
    final phoneCtrl = TextEditingController(text: user.phone ?? '');
    Uint8List? pickedImageBytes;
    String? pickedImageName;
    bool isSaving = false;
    List localAddresses = List.from(_savedAddresses);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> pickAvatar(ImageSource source) async {
              final XFile? file = await _picker.pickImage(
                source: source,
                maxWidth: 600,
                imageQuality: 80,
              );
              if (file != null) {
                final bytes = await file.readAsBytes();
                setSheetState(() {
                  pickedImageBytes = bytes;
                  pickedImageName = file.name;
                });
              }
            }

            Future<void> openAddressFormDialog({int? editIndex}) async {
              final existing =
              editIndex != null ? localAddresses[editIndex] : null;

              final labelCtrl = TextEditingController(
                text: existing != null
                    ? (existing['label'] ?? 'Home').toString()
                    : 'Home',
              );
              final unitCtrl = TextEditingController(
                text: existing != null
                    ? (existing['unit'] ?? '').toString()
                    : '',
              );
              final streetCtrl = TextEditingController(
                text: existing != null
                    ? (existing['street'] ?? existing['address'] ?? '')
                    .toString()
                    : '',
              );
              final postcodeCtrl = TextEditingController(
                text: existing != null
                    ? (existing['postcode'] ?? '').toString()
                    : '',
              );

              String stateVal = 'Selangor';
              if (existing != null &&
                  _malaysiaStates.contains(existing['state']?.toString())) {
                stateVal = existing['state'].toString();
              }

              await showDialog(
                context: ctx,
                builder: (dlgCtx) => StatefulBuilder(
                  builder: (dlgCtx, setDlgState) => AlertDialog(
                    title: Text(editIndex == null
                        ? 'Add Delivery Address'
                        : 'Edit Delivery Address'),
                    content: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            controller: labelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Label (e.g. Home, Office, Hostel)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: unitCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Unit / No.',
                                    hintText: 'A-12-03',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: postcodeCtrl,
                                  keyboardType: TextInputType.number,
                                  maxLength: 5,
                                  decoration: const InputDecoration(
                                    labelText: 'Postcode',
                                    hintText: '47500',
                                    counterText: '',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: streetCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Street / Building Name',
                              hintText: 'Jalan SS15/4, Subang Jaya',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            value: stateVal,
                            decoration: const InputDecoration(
                              labelText: 'State',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: _malaysiaStates
                                .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setDlgState(() => stateVal = val);
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dlgCtx),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final unit = unitCtrl.text.trim();
                          final street = streetCtrl.text.trim();
                          final postcode = postcodeCtrl.text.trim();
                          if (unit.isEmpty ||
                              street.isEmpty ||
                              postcode.length != 5) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Please fill Unit, Street, and 5-digit Postcode.'),
                              ),
                            );
                            return;
                          }

                          final fullAddr =
                              '$unit, $street, $postcode $stateVal';
                          final entryData = {
                            'label': labelCtrl.text.trim().isEmpty
                                ? 'Address'
                                : labelCtrl.text.trim(),
                            'unit': unit,
                            'street': street,
                            'postcode': postcode,
                            'state': stateVal,
                            'address': fullAddr,
                          };

                          final updated = List.from(localAddresses);
                          if (editIndex == null) {
                            updated.add(entryData);
                          } else {
                            updated[editIndex] = entryData;
                          }

                          await _customerService.saveCustomerAddresses(
                            userId: user.userId,
                            addresses: updated,
                          );

                          setSheetState(() => localAddresses = updated);
                          if (mounted) {
                            setState(() => _savedAddresses = updated);
                          }
                          if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                        },
                        child: Text(editIndex == null
                            ? 'Save Address'
                            : 'Update Address'),
                      ),
                    ],
                  ),
                ),
              );
            }

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.88,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'My Customer Profile',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 16),
                      Center(
                        child: CircleAvatar(
                          radius: 46,
                          backgroundColor: const Color(0xFFFFF3EB),
                          backgroundImage: pickedImageBytes != null
                              ? MemoryImage(pickedImageBytes!)
                              : (_avatarUrl != null
                              ? NetworkImage(_avatarUrl!) as ImageProvider
                              : null),
                          child:
                          (pickedImageBytes == null && _avatarUrl == null)
                              ? const Icon(Icons.person,
                              size: 46, color: Color(0xFFFF6B00))
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.camera_alt, size: 18),
                            label: const Text('Take Photo'),
                            onPressed: () => pickAvatar(ImageSource.camera),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.photo_library, size: 18),
                            label: const Text('Upload Photo'),
                            onPressed: () => pickAvatar(ImageSource.gallery),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Full Name',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: phoneCtrl,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // SAVED DELIVERY ADDRESSES SECTION
                      // SAVED DELIVERY ADDRESSES SECTION
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Saved Delivery Addresses',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => openAddressFormDialog(),
                            icon: const Icon(Icons.add_location_alt,
                                size: 18, color: Color(0xFFFF6B00)),
                            label: const Text(
                              'Add Address',
                              style: TextStyle(
                                color: Color(0xFFFF6B00),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (localAddresses.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'No saved addresses yet. Tap "Add Address" to save your Home or Office address for 1-tap checkout!',
                            style:
                            TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        )
                      else
                        ...localAddresses.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final addr = entry.value;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              dense: true,
                              onTap: () =>
                                  openAddressFormDialog(editIndex: idx),
                              leading: const Icon(Icons.location_on,
                                  color: Color(0xFFFF6B00)),
                              title: Text(
                                (addr['label'] ?? 'Address').toString(),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold),
                              ),
                              subtitle:
                              Text((addr['address'] ?? '').toString()),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit Address',
                                    icon: const Icon(Icons.edit_outlined,
                                        color: Color(0xFFFF6B00), size: 20),
                                    onPressed: () =>
                                        openAddressFormDialog(editIndex: idx),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Address',
                                    icon: const Icon(Icons.delete_outline,
                                        color: Colors.redAccent, size: 20),
                                    onPressed: () async {
                                      final updated = List.from(localAddresses)
                                        ..removeAt(idx);
                                      await _customerService
                                          .saveCustomerAddresses(
                                        userId: user.userId,
                                        addresses: updated,
                                      );
                                      setSheetState(
                                              () => localAddresses = updated);
                                      if (mounted) {
                                        setState(
                                                () => _savedAddresses = updated);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(height: 16),

                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                          setSheetState(() => isSaving = true);
                          try {
                            String? newAvatarUrl = _avatarUrl;
                            if (pickedImageBytes != null &&
                                pickedImageName != null) {
                              newAvatarUrl = await _customerService
                                  .uploadCustomerAvatar(
                                userId: user.userId,
                                fileName: pickedImageName!,
                                fileBytes: pickedImageBytes!,
                              );
                            }

                            await _customerService.updateCustomerProfile(
                              userId: user.userId,
                              name: nameCtrl.text,
                              phone: phoneCtrl.text,
                              profileImageUrl: newAvatarUrl,
                            );
                            await authProvider
                                .fetchUserProfile(user.userId);

                            if (mounted) {
                              setState(() => _avatarUrl = newAvatarUrl);
                            }
                            if (ctx.mounted) Navigator.pop(ctx);
                          } catch (e) {
                            setSheetState(() => isSaving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                    content: Text('Update failed: $e')),
                              );
                            }
                          }
                        },
                        child: isSaving
                            ? const CircularProgressIndicator(
                            color: Colors.white)
                            : const Text(
                          'Save Profile',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextButton.icon(
                        icon: const Icon(Icons.storefront,
                            color: Color(0xFFFF6B00)),
                        label:
                        const Text('Switch to Restaurant Owner Dashboard'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(
                              builder: (_) => const RestaurantOwnerScreen(),
                            ),
                          );
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.logout, color: Colors.red),
                        label: const Text('Logout',
                            style: TextStyle(color: Colors.red)),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await authProvider.logout();
                          if (mounted) {
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                  builder: (_) => const AuthScreen()),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ==========================================================
  // CATEGORIZED RESTAURANT MENU BROWSER SHEET
  // ==========================================================
  Widget _buildCustomerFoodCard(
      dynamic restaurant,
      dynamic item,
      VoidCallback refreshSheet,
      ) {
    const primaryOrange = Color(0xFFFF6B00);
    final price = (item['price'] as num?)?.toDouble() ?? 0.0;
    final desc = (item['description'] ?? '').toString();

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            item['image_url'] != null
                ? ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                item['image_url'],
                width: 64,
                height: 64,
                fit: BoxFit.cover,
              ),
            )
                : Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3EB),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.fastfood, color: primaryOrange),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item['food_name'] ?? '',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      desc,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                      const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'RM ${price.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: primaryOrange,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryOrange,
                foregroundColor: Colors.white,
                padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
              onPressed: () => _handleAddButtonTap(
                restaurant,
                item,
                onSheetUpdated: refreshSheet,
              ),
              child: const Text('+ Add'),
            ),
          ],
        ),
      ),
    );
  }

  void _openRestaurantMenuSheet(dynamic restaurant) {
    const primaryOrange = Color(0xFFFF6B00);
    final menus = (restaurant['menus'] as List?) ?? [];
    final availableMenus =
    menus.where((m) => m['availability'] != false).toList();

    final preferredOrder = ['Rice', 'Noodles', 'Food', 'Beverages', 'Desserts'];
    final Set<String> foundCats = {};
    for (final m in availableMenus) {
      final cat = (m['category'] ?? 'Others').toString().trim();
      if (cat.isNotEmpty) foundCats.add(cat);
    }

    final List<String> orderedCategories = [];
    for (final p in preferredOrder) {
      if (foundCats.contains(p)) {
        orderedCategories.add(p);
        foundCats.remove(p);
      }
    }
    orderedCategories.addAll(foundCats);

    final List<String> categoryTabs = ['All', ...orderedCategories];
    String selectedMenuCategory = 'All';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final filteredItems = selectedMenuCategory == 'All'
                ? availableMenus
                : availableMenus
                .where((m) =>
            (m['category'] ?? 'Others') == selectedMenuCategory)
                .toList();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.82,
              maxChildSize: 0.95,
              builder: (_, scrollCtrl) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  restaurant['restaurant_name'] ?? 'Menu',
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  restaurant['address'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.black54,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (orderedCategories.isNotEmpty)
                        SizedBox(
                          height: 40,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: categoryTabs.length,
                            itemBuilder: (_, idx) {
                              final cat = categoryTabs[idx];
                              final isSelected = selectedMenuCategory == cat;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(cat),
                                  selected: isSelected,
                                  selectedColor: primaryOrange,
                                  labelStyle: TextStyle(
                                    color: isSelected
                                        ? Colors.white
                                        : Colors.black87,
                                    fontWeight: isSelected
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                  onSelected: (_) => setSheetState(
                                        () => selectedMenuCategory = cat,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const Divider(height: 20),
                      Expanded(
                        child: availableMenus.isEmpty
                            ? const Center(
                          child: Text(
                            'This restaurant has not added menu items yet.',
                          ),
                        )
                            : selectedMenuCategory == 'All'
                            ? ListView(
                          controller: scrollCtrl,
                          children: orderedCategories.map((cat) {
                            final itemsInCat = availableMenus
                                .where((m) =>
                            (m['category'] ?? 'Others') ==
                                cat)
                                .toList();
                            if (itemsInCat.isEmpty) {
                              return const SizedBox.shrink();
                            }

                            return Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                      top: 6, bottom: 8),
                                  child: Row(
                                    children: [
                                      Text(
                                        cat,
                                        style: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.bold,
                                          color: primaryOrange,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets
                                            .symmetric(
                                            horizontal: 8,
                                            vertical: 2),
                                        decoration: BoxDecoration(
                                          color: primaryOrange
                                              .withOpacity(0.12),
                                          borderRadius:
                                          BorderRadius.circular(
                                              12),
                                        ),
                                        child: Text(
                                          '${itemsInCat.length}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight:
                                            FontWeight.bold,
                                            color: primaryOrange,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ...itemsInCat.map(
                                      (item) => _buildCustomerFoodCard(
                                    restaurant,
                                    item,
                                        () => setSheetState(() {}),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                            );
                          }).toList(),
                        )
                            : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: filteredItems.length,
                          itemBuilder: (_, idx) =>
                              _buildCustomerFoodCard(
                                restaurant,
                                filteredItems[idx],
                                    () => setSheetState(() {}),
                              ),
                        ),
                      ),
                      if (_totalCartItems > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: primaryOrange,
                                foregroundColor: Colors.white,
                                padding:
                                const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.shopping_cart_checkout),
                              label: Text(
                                'View Cart ($_totalCartItems items • RM ${_cartSubtotal.toStringAsFixed(2)})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                              ),
                              onPressed: () {
                                Navigator.pop(ctx);
                                _openCartAndCheckoutSheet();
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  // ==========================================================
  // 3 & 5. CART & CHECKOUT SHEET (SAVED ADDRESS SELECTOR + 12KM)
  // ==========================================================
  void _openCartAndCheckoutSheet() {
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your cart is empty!')),
      );
      return;
    }

    final unitCtrl = TextEditingController();
    final streetCtrl = TextEditingController();
    final postcodeCtrl = TextEditingController();
    String selectedState = 'Kuala Lumpur';
    int? selectedSavedIdx;
    String? rangeStatusText;
    bool isWithinRange = true;
    bool isCheckingRange = false;

    // Pre-fill first saved address if available
    if (_savedAddresses.isNotEmpty) {
      selectedSavedIdx = 0;
      final first = _savedAddresses[0];
      unitCtrl.text = (first['unit'] ?? '').toString();
      streetCtrl.text = (first['street'] ?? first['address'] ?? '').toString();
      postcodeCtrl.text = (first['postcode'] ?? '').toString();
      final savedState = (first['state'] ?? '').toString();
      if (_malaysiaStates.contains(savedState)) {
        selectedState = savedState;
      }
    }

    String selectedPayment = 'Credit / Debit Card (Stripe)';
    bool isPlacingOrder = false;

    const paymentOptions = [
      'Credit / Debit Card (Stripe)',
      'GrabPay / E-Wallet (Stripe)',
      'Cash on Delivery',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            double subtotal = 0;
            for (final item in _cart) {
              final price = (item['price'] as num).toDouble();
              final qty = (item['quantity'] as num).toInt();
              subtotal += price * qty;
            }
            const double deliveryFee = 4.00;
            final double grandTotal = subtotal + deliveryFee;

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Cart & Checkout',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() => _cart.clear());
                            Navigator.of(sheetCtx).pop();
                          },
                          child: const Text(
                            'Clear Cart',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 16),

                    // Cart Items
                    ...List.generate(_cart.length, (idx) {
                      final item = _cart[idx];
                      final qty = (item['quantity'] as num).toInt();
                      final price = (item['price'] as num).toDouble();
                      final addonsText =
                      (item['selected_addons'] ?? '').toString();

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${item['food_name']}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (addonsText.isNotEmpty)
                                    Text(
                                      addonsText,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.black54,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline,
                                  size: 20),
                              onPressed: () {
                                setState(() {
                                  if (qty > 1) {
                                    _cart[idx]['quantity'] = qty - 1;
                                  } else {
                                    _cart.removeAt(idx);
                                  }
                                });
                                if (_cart.isEmpty) {
                                  Navigator.of(sheetCtx).pop();
                                } else {
                                  setSheetState(() {});
                                }
                              },
                            ),
                            Text(
                              '$qty',
                              style:
                              const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline,
                                  size: 20),
                              onPressed: () {
                                setState(() {
                                  _cart[idx]['quantity'] = qty + 1;
                                });
                                setSheetState(() {});
                              },
                            ),
                            SizedBox(
                              width: 72,
                              child: Text(
                                'RM ${(price * qty).toStringAsFixed(2)}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    const Divider(height: 20),

                    // Delivery Address Section + Saved Address Chips
                    const Text(
                      'Delivery Address',
                      style:
                      TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    if (_savedAddresses.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 38,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _savedAddresses.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final saved = _savedAddresses[idx];
                            final isSelected = selectedSavedIdx == idx;
                            return ChoiceChip(
                              avatar: Icon(
                                Icons.location_on,
                                size: 16,
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFFFF6B00),
                              ),
                              label: Text((saved['label'] ?? 'Saved').toString()),
                              selected: isSelected,
                              selectedColor: const Color(0xFFFF6B00),
                              labelStyle: TextStyle(
                                color:
                                isSelected ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                              onSelected: (_) {
                                setSheetState(() {
                                  selectedSavedIdx = idx;
                                  unitCtrl.text =
                                      (saved['unit'] ?? '').toString();
                                  streetCtrl.text = (saved['street'] ??
                                      saved['address'] ??
                                      '')
                                      .toString();
                                  postcodeCtrl.text =
                                      (saved['postcode'] ?? '').toString();
                                  final st = (saved['state'] ?? '').toString();
                                  if (_malaysiaStates.contains(st)) {
                                    selectedState = st;
                                  }
                                });
                              },
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: unitCtrl,
                            onChanged: (_) =>
                                setSheetState(() => selectedSavedIdx = null),
                            decoration: const InputDecoration(
                              labelText: 'Unit / No.',
                              hintText: 'e.g. A-12-03',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: postcodeCtrl,
                            keyboardType: TextInputType.number,
                            maxLength: 5,
                            onChanged: (_) =>
                                setSheetState(() => selectedSavedIdx = null),
                            decoration: const InputDecoration(
                              labelText: 'Postcode',
                              hintText: '47500',
                              counterText: '',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: streetCtrl,
                      onChanged: (_) =>
                          setSheetState(() => selectedSavedIdx = null),
                      decoration: const InputDecoration(
                        labelText: 'Street / Building Name',
                        hintText: 'e.g. Jalan SS15/4, Subang Jaya',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedState,
                      decoration: const InputDecoration(
                        labelText: 'State',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _malaysiaStates
                          .map((s) =>
                          DropdownMenuItem(value: s, child: Text(s)))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setSheetState(() {
                            selectedState = val;
                            selectedSavedIdx = null;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.near_me, size: 16),
                          label: Text(isCheckingRange
                              ? 'Checking...'
                              : 'Check Delivery Range'),
                          onPressed: isCheckingRange
                              ? null
                              : () async {
                            final unit = unitCtrl.text.trim();
                            final street = streetCtrl.text.trim();
                            final postcode = postcodeCtrl.text.trim();
                            if (unit.isEmpty ||
                                street.isEmpty ||
                                postcode.length != 5) {
                              setSheetState(() {
                                rangeStatusText =
                                'Enter Unit, Street & 5-digit Postcode first.';
                                isWithinRange = false;
                              });
                              return;
                            }
                            setSheetState(() => isCheckingRange = true);
                            try {
                              final restId =
                              _cart.first['restaurant_id'].toString();
                              final restObj = _allRestaurants.firstWhere(
                                    (r) =>
                                r['restaurant_id'].toString() ==
                                    restId,
                                orElse: () => <String, dynamic>{},
                              );
                              final km = await _customerService
                                  .checkDeliveryDistanceKm(
                                fullAddress:
                                '$unit, $street, $postcode $selectedState',
                                restaurantLat:
                                (restObj['latitude'] as num?)
                                    ?.toDouble(),
                                restaurantLng:
                                (restObj['longitude'] as num?)
                                    ?.toDouble(),
                                maxRadiusKm: 12.0,
                              );
                              setSheetState(() {
                                isCheckingRange = false;
                                isWithinRange = true;
                                rangeStatusText =
                                'Within delivery range (${km.toStringAsFixed(1)} km / 12.0 km max)';
                              });
                            } catch (e) {
                              setSheetState(() {
                                isCheckingRange = false;
                                isWithinRange = false;
                                rangeStatusText = e
                                    .toString()
                                    .replaceAll('Exception: ', '');
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    if (rangeStatusText != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isWithinRange
                              ? Colors.green.shade50
                              : Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isWithinRange
                                ? Colors.green.shade300
                                : Colors.red.shade300,
                          ),
                        ),
                        child: Text(
                          rangeStatusText!,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: isWithinRange
                                ? Colors.green.shade800
                                : Colors.red.shade800,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Payment Method Selector
                    const Text(
                      'Payment Method',
                      style:
                      TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: selectedPayment,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: paymentOptions
                          .map((p) =>
                          DropdownMenuItem(value: p, child: Text(p)))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setSheetState(() => selectedPayment = val);
                        }
                      },
                    ),
                    const SizedBox(height: 14),

                    // Price Breakdown
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Subtotal'),
                        Text('RM ${subtotal.toStringAsFixed(2)}'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Delivery Fee'),
                        Text('RM 4.00'),
                      ],
                    ),
                    const Divider(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Total',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'RM ${grandTotal.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Color(0xFFFF6B00),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Pay & Place Order Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: isPlacingOrder
                            ? null
                            : () async {
                          final unit = unitCtrl.text.trim();
                          final street = streetCtrl.text.trim();
                          final postcode = postcodeCtrl.text.trim();

                          if (unit.isEmpty ||
                              street.isEmpty ||
                              postcode.length != 5) {
                            showDialog(
                              context: context,
                              builder: (valCtx) => AlertDialog(
                                title: const Text('Incomplete Address'),
                                content: const Text(
                                  'Please enter Unit, Street, and a 5-digit Postcode.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(valCtx).pop(),
                                    child: const Text('OK'),
                                  ),
                                ],
                              ),
                            );
                            return;
                          }

                          final formattedAddress =
                              '$unit, $street, $postcode $selectedState';

                          setSheetState(() => isPlacingOrder = true);
                          try {
                            final user = context
                                .read<AuthProvider>()
                                .currentUser!;
                            final restId =
                            _cart.first['restaurant_id'].toString();

                            // 1. 12km Geofencing Distance Check
                            final restObj = _allRestaurants.firstWhere(
                                  (r) =>
                              r['restaurant_id'].toString() == restId,
                              orElse: () => <String, dynamic>{},
                            );
                            final double? restLat =
                            (restObj['latitude'] as num?)?.toDouble();
                            final double? restLng =
                            (restObj['longitude'] as num?)
                                ?.toDouble();

                            final distanceKm = await _customerService
                                .checkDeliveryDistanceKm(
                              fullAddress: formattedAddress,
                              restaurantLat: restLat,
                              restaurantLng: restLng,
                              maxRadiusKm: 12.0,
                            );

                            // 2. Stripe PaymentSheet
                            if (selectedPayment.contains('Stripe')) {
                              final paid =
                              await StripeService.payWithStripeSheet(
                                amountInRM: grandTotal,
                                customerName: user.name,
                                customerEmail: user.email,
                              );

                              if (!paid) {
                                if (sheetCtx.mounted) {
                                  setSheetState(
                                          () => isPlacingOrder = false);
                                }
                                return;
                              }
                            }

                            // 3. Save Order in Supabase
                            await _customerService.placeOrder(
                              customerId: user.userId,
                              restaurantId: restId,
                              subtotal: subtotal,
                              deliveryFee: deliveryFee,
                              deliveryAddress: formattedAddress,
                              paymentMethod: selectedPayment,
                              cartItems: _cart,
                            );

                            // 4. Close Bottom Sheet FIRST, then show Confirmation Dialog
                            if (sheetCtx.mounted) {
                              Navigator.of(sheetCtx).pop();
                            }
                            if (!mounted) return;

                            setState(() => _cart.clear());

                            await showDialog(
                              context: context,
                              barrierDismissible: false,
                              builder: (dialogCtx) => AlertDialog(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                title: const Row(
                                  children: [
                                    Icon(
                                      Icons.check_circle,
                                      color: Colors.green,
                                      size: 28,
                                    ),
                                    SizedBox(width: 8),
                                    Text('Order Confirmed!'),
                                  ],
                                ),
                                content: Text(
                                  'Paid RM ${grandTotal.toStringAsFixed(2)} via $selectedPayment.\n'
                                      'Distance: ${distanceKm.toStringAsFixed(1)} km (within 12km zone).\n'
                                      'Delivering to: $formattedAddress',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () {
                                      Navigator.of(dialogCtx).pop();
                                    },
                                    child: const Text('Done'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor:
                                      const Color(0xFFFF6B00),
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () async {
                                      Navigator.of(dialogCtx).pop();
                                      await Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                          const OrderTrackingScreen(),
                                        ),
                                      );
                                      _loadCustomerHome();
                                    },
                                    child: const Text('Track Order'),
                                  ),
                                ],
                              ),
                            );
                          } catch (e) {
                            if (sheetCtx.mounted) {
                              setSheetState(
                                      () => isPlacingOrder = false);
                            }
                            if (!mounted) return;
                            showDialog(
                              context: context,
                              builder: (errCtx) => AlertDialog(
                                title: const Text('Checkout Error'),
                                content: Text(e.toString()),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(errCtx).pop(),
                                    child: const Text('Close'),
                                  ),
                                ],
                              ),
                            );
                          }
                        },
                        child: isPlacingOrder
                            ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.5,
                          ),
                        )
                            : Text(
                          selectedPayment.contains('Stripe')
                              ? 'Pay RM ${grandTotal.toStringAsFixed(2)} with Stripe'
                              : 'Place Order (RM ${grandTotal.toStringAsFixed(2)})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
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

  @override
  Widget build(BuildContext context) {
    const primaryOrange = Color(0xFFFF6B00);
    final user = context.watch<AuthProvider>().currentUser;

    final displayedRestaurants = _recommendedRestaurants.isNotEmpty
        ? _recommendedRestaurants
        : _customerService.analyzeByCuisinePreference(
      _allRestaurants,
      _selectedCuisine,
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Snackzy',
                style: TextStyle(fontWeight: FontWeight.bold)),
            Text(
              'Hi, ${user?.name ?? 'Foodie'}!',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        backgroundColor: primaryOrange,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'My Orders & Tracking',
            icon: const Icon(Icons.receipt_long),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const OrderTrackingScreen()),
              );
              _loadCustomerHome();
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GestureDetector(
              onTap: _openCustomerProfileSheet,
              child: CircleAvatar(
                radius: 18,
                backgroundColor: Colors.white,
                backgroundImage:
                _avatarUrl != null ? NetworkImage(_avatarUrl!) : null,
                child: _avatarUrl == null
                    ? const Icon(Icons.person, color: primaryOrange)
                    : null,
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: primaryOrange,
        foregroundColor: Colors.white,
        onPressed: _openCartAndCheckoutSheet,
        icon: const Icon(Icons.shopping_cart),
        label: Text(
          '$_totalCartItems items • RM ${_cartSubtotal.toStringAsFixed(2)}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: primaryOrange))
          : RefreshIndicator(
        onRefresh: _loadCustomerHome,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            // ACTIVE DELIVERY ADDRESS BAR (LET USER SWITCH HOUSE/OFFICE ON HOME)
            if (_savedAddresses.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3EB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: primaryOrange.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.location_on,
                        color: primaryOrange, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          isExpanded: true,
                          isDense: true,
                          value: _activeAddressIndex <
                              _savedAddresses.length
                              ? _activeAddressIndex
                              : 0,
                          items: _savedAddresses
                              .asMap()
                              .entries
                              .map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            return DropdownMenuItem<int>(
                              value: idx,
                              child: Text(
                                'Deliver to ${item['label']}: ${item['address']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (val) async {
                            if (val != null) {
                              setState(() => _activeAddressIndex = val);
                              await _updateActiveAddressCoordinates();
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ] else ...[
              InkWell(
                onTap: _openCustomerProfileSheet,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.add_location_alt,
                          color: primaryOrange, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Add your house address in Profile to see which restaurants are within 12km',
                          style: TextStyle(
                              fontSize: 12, color: Colors.black87),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            // 1. TOP 10 RANKING RECTANGLE BANNER
            InkWell(
              onTap: _openTop10RankingSheet,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF6B00), Color(0xFFFF9248)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: primaryOrange.withOpacity(0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.emoji_events,
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Top 10 Ranking Restaurants',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Based on 5.0 ★ customer feedback • Tap to view leaderboard',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_ios,
                        color: Colors.white, size: 18),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 18),

            // 4. AI PERSONALIZATION CUISINE SELECTOR
            const Row(
              children: [
                Icon(Icons.auto_awesome, color: primaryOrange, size: 20),
                SizedBox(width: 6),
                Text(
                  'AI Food Personalization',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Pick your favourite cuisine so AI can recommend matching restaurants:',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _cuisineOptions.length,
                itemBuilder: (_, idx) {
                  final cuisine = _cuisineOptions[idx];
                  final selected = _selectedCuisine == cuisine;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(cuisine),
                      selected: selected,
                      selectedColor: primaryOrange,
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : Colors.black87,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                      onSelected: (_) => _onCuisineSelected(cuisine),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 18),

            // ALL RESTAURANTS BELOW TOP 10 RANKING
            Text(
              _selectedCuisine == 'All'
                  ? 'All Restaurants (${displayedRestaurants.length})'
                  : 'AI Recommended for $_selectedCuisine (${displayedRestaurants.length})',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),

            if (displayedRestaurants.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                alignment: Alignment.center,
                child: Text(
                  _selectedCuisine == 'All'
                      ? 'No restaurants registered yet.'
                      : 'No restaurants matched "$_selectedCuisine" yet. Try another preference or tap All!',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black54),
                ),
              )
            else
              ...displayedRestaurants.map((rest) {
                final rating =
                    (rest['rating'] as num?)?.toDouble() ?? 4.5;
                final menuCount =
                    ((rest['menus'] as List?) ?? []).length;
                final aiReason = (rest['ai_reason'] ?? '').toString();

                final double? restLat =
                (rest['latitude'] as num?)?.toDouble();
                final double? restLng =
                (rest['longitude'] as num?)?.toDouble();

                double? estDistanceKm;
                if (_customerLat != null &&
                    _customerLng != null &&
                    restLat != null &&
                    restLng != null) {
                  estDistanceKm =
                      _customerService.estimateRoadDistanceKm(
                        lat1: _customerLat!,
                        lng1: _customerLng!,
                        lat2: restLat,
                        lng2: restLng,
                      );
                }
                final bool isOutOfRange =
                    estDistanceKm != null && estDistanceKm > 12.0;

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openRestaurantMenuSheet(rest),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            width: 60,
                            height: 60,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF3EB),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.restaurant,
                              color: primaryOrange,
                              size: 30,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,
                              children: [
                                // 第一排：店名 + 星星评分在同一排
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        rest['restaurant_name'] ??
                                            'Restaurant',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    const Icon(Icons.star,
                                        color: Colors.amber, size: 16),
                                    const SizedBox(width: 4),
                                    Text(
                                      rating.toStringAsFixed(1),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                // 第二排：餐馆地址
                                Text(
                                  rest['address'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.black54,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                // 第三排：只保留 items 数量 和 距离徽章
                                Row(
                                  children: [
                                    Text(
                                      '$menuCount items',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: primaryOrange,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    if (estDistanceKm != null)
                                      Container(
                                        padding:
                                        const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2),
                                        decoration: BoxDecoration(
                                          color: isOutOfRange
                                              ? Colors.red.shade50
                                              : Colors.green.shade50,
                                          borderRadius:
                                          BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          isOutOfRange
                                              ? '${estDistanceKm.toStringAsFixed(1)} km • Out of range'
                                              : '${estDistanceKm.toStringAsFixed(1)} km • In range',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: isOutOfRange
                                                ? Colors.red.shade700
                                                : Colors.green.shade700,
                                          ),
                                        ),
                                      )
                                    else
                                      Container(
                                        padding:
                                        const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade200,
                                          borderRadius:
                                          BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          'Distance unavailable',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.black54,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right,
                              color: Colors.grey),
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}