import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'dart:typed_data';
import '../../models/menu_item_model.dart';
import '../../models/restaurant_model.dart';
import '../../providers/auth_provider.dart';
import '../../services/menu_crud_service.dart';
import '../../services/order_service.dart';
import '../auth/auth_screen.dart';
import '../customer/home_screen.dart';
import 'sale_report.dart';

class RestaurantOwnerScreen extends StatefulWidget {
  const RestaurantOwnerScreen({super.key});

  @override
  State<RestaurantOwnerScreen> createState() => _RestaurantOwnerScreenState();
}

class _RestaurantOwnerScreenState extends State<RestaurantOwnerScreen>
    with SingleTickerProviderStateMixin {
  final MenuCrudService _crudService = MenuCrudService();
  final OrderService _orderService = OrderService();
  final ImagePicker _imagePicker = ImagePicker();

  late TabController _tabController;

  RestaurantModel? _restaurant;
  List<MenuItemModel> _menuItems = [];
  List<dynamic> _orders = [];
  bool _isLoading = true;
  bool _isLoadingOrders = false;
  String _selectedCategory = 'All';

  DateTime? _selectedOrderDate;

  String _formatOrderDate(dynamic raw) {
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$d/$m/${dt.year} • $h:$min $ampm';
  }

  bool _isSameDay(dynamic raw, DateTime target) {
    final dt = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (dt == null) return false;
    return dt.year == target.year &&
        dt.month == target.month &&
        dt.day == target.day;
  }

  // Customizable & reorderable category list (Rice first, Desserts last)
  List<String> _customCategories = [
    'Rice',
    'Noodles',
    'Beverages',
    'Desserts',
  ];

  List<String> get _filterTabs => ['All', ..._customCategories];

  // Preset KL/Malaysia Google Maps locations
  final List<dynamic> _mapLocations = [
    {
      'label': 'Bukit Bintang, Kuala Lumpur',
      'lat': 3.1466,
      'lng': 101.7113,
    },
    {
      'label': 'Setapak, Kuala Lumpur (TARUMT Area)',
      'lat': 3.2150,
      'lng': 101.7266,
    },
    {
      'label': 'KLCC, Kuala Lumpur',
      'lat': 3.1579,
      'lng': 101.7116,
    },
    {
      'label': 'Bangsar South, Kuala Lumpur',
      'lat': 3.1112,
      'lng': 101.6669,
    },
    {
      'label': 'Petaling Jaya, Selangor',
      'lat': 3.1073,
      'lng': 101.6067,
    },
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {}); // Updates FAB visibility per tab
    });
    _loadOwnerData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadOwnerData() async {
    final user = context.read<AuthProvider>().currentUser;
    if (user == null) return;

    setState(() => _isLoading = true);
    final rest = await _crudService.getMyRestaurant(user.userId);
    List<MenuItemModel> items = [];
    List<dynamic> orders = [];
    if (rest != null) {
      items = await _crudService.getMenuItems(rest.restaurantId);
      _syncCategoriesFromItems(items);
      try {
        orders = await _orderService.getRestaurantOrders(rest.restaurantId);
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _restaurant = rest;
        _menuItems = items;
        _orders = orders;
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshMenuOnly() async {
    if (_restaurant == null) return;
    final items = await _crudService.getMenuItems(_restaurant!.restaurantId);
    if (mounted) {
      setState(() {
        _menuItems = items;
        _syncCategoriesFromItems(items);
      });
    }
  }

  Future<void> _refreshOrdersOnly() async {
    if (_restaurant == null) return;
    setState(() => _isLoadingOrders = true);
    try {
      final orders =
      await _orderService.getRestaurantOrders(_restaurant!.restaurantId);
      if (mounted) {
        setState(() {
          _orders = orders;
          _isLoadingOrders = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingOrders = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load orders: $e')),
        );
      }
    }
  }

  // Ensures any existing database category appears in the list if items use it
  void _syncCategoriesFromItems(List<MenuItemModel> items) {
    for (final item in items) {
      if (item.category.isNotEmpty && !_customCategories.contains(item.category)) {
        _customCategories.add(item.category);
      }
    }
  }

  // ==========================================================
  // ORDER STATUS PROGRESSION HELPERS
  // ==========================================================
  String? _nextStatus(String current) {
    final s = current.toLowerCase();
    if (s.contains('plac') || s.contains('pend')) return 'Preparing';
    if (s.contains('prepar') || s.contains('cook')) return 'On the Way';
    if (s.contains('way') || s.contains('out')) return 'Completed';
    return null; // Already Completed
  }

  String _nextActionLabel(String current) {
    final s = current.toLowerCase();
    if (s.contains('plac') || s.contains('pend')) return 'Accept & Prepare';
    if (s.contains('prepar') || s.contains('cook')) return 'Send Out for Delivery';
    if (s.contains('way') || s.contains('out')) return 'Mark Completed';
    return 'Completed';
  }

  Color _statusColor(String status) {
    final s = status.toLowerCase();
    if (s.contains('complet')) return Colors.green;
    if (s.contains('way')) return Colors.blue;
    if (s.contains('prepar')) return Colors.orange;
    return Colors.deepPurple;
  }

  Future<void> _advanceOrderStatus(dynamic order) async {
    final currentStatus = (order['status'] ?? 'Placed').toString();
    final next = _nextStatus(currentStatus);
    if (next == null) return;

    final orderId = (order['order_id'] ?? order['id']).toString();
    try {
      await _orderService.updateOrderStatus(
        orderId: orderId,
        restaurantId: _restaurant!.restaurantId,
        newStatus: next,
      );
      await _refreshOrdersOnly();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Order #${orderId.length > 6 ? orderId.substring(0, 6) : orderId} updated to "$next"',
            ),
            backgroundColor: const Color(0xFFFF6B00),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update status: $e')),
        );
      }
    }
  }

  int get _activeOrdersCount {
    return _orders.where((o) {
      final s = (o['status'] ?? 'Placed').toString().toLowerCase();
      return !s.contains('complet');
    }).length;
  }
  void _openOptionGroupsManager() async {
    if (_restaurant == null) return;
    List groups = await _crudService.getOptionGroups(_restaurant!.restaurantId);
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> reloadGroups() async {
              final fresh =
              await _crudService.getOptionGroups(_restaurant!.restaurantId);
              setSheetState(() => groups = fresh);
            }

            void openGroupEditor({Map? existingGroup}) {
              final nameCtrl = TextEditingController(
                text: existingGroup?['group_name']?.toString() ?? '',
              );
              String groupType =
                  existingGroup?['group_type']?.toString() ?? 'variant';
              List options = existingGroup?['options'] is List
                  ? List.from(existingGroup!['options'])
                  : [];

              final existingLinks =
                  (existingGroup?['menu_item_option_links'] as List?) ?? [];
              final Set selectedMenuIds = existingLinks
                  .map((l) => l['menu_id'].toString())
                  .toSet();

              showDialog(
                context: context,
                builder: (dCtx) {
                  return StatefulBuilder(
                    builder: (dCtx, setDialogState) {
                      return AlertDialog(
                        title: Text(existingGroup == null
                            ? 'Create Variant / Add-On Group'
                            : 'Edit Option Group'),
                        content: SizedBox(
                          width: double.maxFinite,
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextField(
                                  controller: nameCtrl,
                                  decoration: const InputDecoration(
                                    labelText:
                                    'Group Name (e.g. Ice Level, Extra Toppings)',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                                const SizedBox(height: 12),

                                // Choose Type: Variant (Required 1) vs Group (Optional 0-99)
                                const Text(
                                  'Selection Rule:',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                RadioListTile<String>(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Variant (Required — Choose 1)'),
                                  subtitle: const Text('e.g. Less Ice / Normal Ice'),
                                  value: 'variant',
                                  groupValue: groupType,
                                  onChanged: (v) =>
                                      setDialogState(() => groupType = v!),
                                ),
                                RadioListTile<String>(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text(
                                      'Add-On Group (Optional — Choose 0 to Many)'),
                                  subtitle:
                                  const Text('e.g. Add Hotdog RM2, Add Egg RM1.50'),
                                  value: 'addon',
                                  groupValue: groupType,
                                  onChanged: (v) =>
                                      setDialogState(() => groupType = v!),
                                ),
                                const Divider(),

                                // Choices inside this group
                                Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Choices in this Group',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold),
                                    ),
                                    TextButton.icon(
                                      icon: const Icon(Icons.add, size: 18),
                                      label: const Text('Add'),
                                      onPressed: () {
                                        final cName = TextEditingController();
                                        final cPrice =
                                        TextEditingController(text: '0.00');
                                        showDialog(
                                          context: context,
                                          builder: (innerCtx) => AlertDialog(
                                            title: const Text('Add Choice'),
                                            content: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                TextField(
                                                  controller: cName,
                                                  decoration:
                                                  const InputDecoration(
                                                    labelText:
                                                    'Choice Name (e.g. Less Ice)',
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                TextField(
                                                  controller: cPrice,
                                                  keyboardType:
                                                  const TextInputType
                                                      .numberWithOptions(
                                                      decimal: true),
                                                  decoration:
                                                  const InputDecoration(
                                                    labelText:
                                                    'Extra Price RM (0 = Free)',
                                                  ),
                                                ),
                                              ],
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(innerCtx),
                                                child: const Text('Cancel'),
                                              ),
                                              ElevatedButton(
                                                onPressed: () {
                                                  if (cName.text
                                                      .trim()
                                                      .isNotEmpty) {
                                                    setDialogState(() {
                                                      options.add({
                                                        'name':
                                                        cName.text.trim(),
                                                        'price':
                                                        double.tryParse(
                                                            cPrice.text
                                                                .trim()) ??
                                                            0.0,
                                                      });
                                                    });
                                                  }
                                                  Navigator.pop(innerCtx);
                                                },
                                                child: const Text('Add'),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                                ...options.asMap().entries.map((e) {
                                  final p =
                                      (e.value['price'] as num?)?.toDouble() ??
                                          0.0;
                                  return ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(e.value['name'].toString()),
                                    subtitle: Text(p == 0
                                        ? 'Free'
                                        : '+ RM ${p.toStringAsFixed(2)}'),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.delete_outline,
                                          color: Colors.red, size: 18),
                                      onPressed: () => setDialogState(
                                              () => options.removeAt(e.key)),
                                    ),
                                  );
                                }),
                                const Divider(),

                                // Connect this group to multiple menu items at once
                                const Text(
                                  'Apply to Menu Items (Tick all that use this):',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                ..._menuItems.map((item) {
                                  final isChecked =
                                  selectedMenuIds.contains(item.menuId);
                                  return CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    value: isChecked,
                                    title: Text(item.foodName),
                                    subtitle: Text(item.category),
                                    onChanged: (checked) {
                                      setDialogState(() {
                                        if (checked == true) {
                                          selectedMenuIds.add(item.menuId);
                                        } else {
                                          selectedMenuIds.remove(item.menuId);
                                        }
                                      });
                                    },
                                  );
                                }),
                              ],
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dCtx),
                            child: const Text('Cancel'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF6B00),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () async {
                              if (nameCtrl.text.trim().isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Please enter a Group Name.'),
                                  ),
                                );
                                return;
                              }
                              if (options.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Please tap "+ Add Choice" and add at least 1 option.'),
                                  ),
                                );
                                return;
                              }
                              try {
                                await _crudService.saveOptionGroup(
                                  groupId: existingGroup?['group_id']?.toString(),
                                  restaurantId: _restaurant!.restaurantId,
                                  groupName: nameCtrl.text,
                                  groupType: groupType,
                                  options: options,
                                  linkedMenuIds: selectedMenuIds.toList(),
                                );
                                if (dCtx.mounted) Navigator.pop(dCtx);
                                await reloadGroups();
                              } catch (e) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Save failed: $e')),
                                  );
                                }
                              }
                            },
                            child: const Text('Save Group'),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Variants & Groups',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New Group'),
                        onPressed: () => openGroupEditor(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (groups.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No reusable groups yet.\nCreate e.g. "Ice Level" (Variant) or "Add-Ons" (Optional) and link them to your items.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black54),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 340),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: groups.length,
                        itemBuilder: (_, idx) {
                          final g = groups[idx];
                          final isVar = g['group_type'] == 'variant';
                          final linkedCount =
                              ((g['menu_item_option_links'] as List?) ?? [])
                                  .length;
                          return Card(
                            child: ListTile(
                              title: Text(
                                g['group_name'].toString(),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                '${isVar ? "Variant (Required 1)" : "Add-On Group (Optional)"} • Linked to $linkedCount item(s)',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit,
                                        color: Colors.blue),
                                    onPressed: () =>
                                        openGroupEditor(existingGroup: g),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete,
                                        color: Colors.red),
                                    onPressed: () async {
                                      await _crudService.deleteOptionGroup(
                                          g['group_id'].toString());
                                      await reloadGroups();
                                    },
                                  ),
                                ],
                              ),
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
  // DIALOG: REORDER, ADD, OR REMOVE CATEGORIES
  // ==========================================================
  void _openManageCategoriesSheet() {
    final newCatCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Manage & Reorder Categories',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Drag the handle (=) to change display order in "All" view.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),

                  // Add new category row
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newCatCtrl,
                          decoration: const InputDecoration(
                            hintText: 'New category (e.g. Snacks)',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          final name = newCatCtrl.text.trim();
                          if (name.isNotEmpty && !_customCategories.contains(name)) {
                            setState(() => _customCategories.add(name));
                            setSheetState(() => newCatCtrl.clear());
                          }
                        },
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Reorderable & Deletable List
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      itemCount: _customCategories.length,
                      onReorder: (oldIndex, newIndex) {
                        setState(() {
                          if (newIndex > oldIndex) newIndex -= 1;
                          final moved = _customCategories.removeAt(oldIndex);
                          _customCategories.insert(newIndex, moved);
                        });
                        setSheetState(() {});
                      },
                      itemBuilder: (_, index) {
                        final cat = _customCategories[index];
                        return ListTile(
                          key: ValueKey(cat),
                          leading: const Icon(Icons.drag_handle, color: Colors.grey),
                          title: Text(
                            cat,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          trailing: _customCategories.length > 1
                              ? IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            onPressed: () async {
                              final fallback = _customCategories
                                  .firstWhere((c) => c != cat);

                              // Reassign existing items in this category to fallback
                              final affected = _menuItems
                                  .where((m) => m.category == cat)
                                  .toList();
                              for (final item in affected) {
                                await _crudService.updateMenuItem(
                                  menuId: item.menuId,
                                  foodName: item.foodName,
                                  description: item.description,
                                  price: item.price,
                                  category: fallback,
                                  tags: item.tags,
                                  availability: item.availability,
                                );
                              }

                              setState(() {
                                _customCategories.remove(cat);
                                if (_selectedCategory == cat) {
                                  _selectedCategory = 'All';
                                }
                              });
                              setSheetState(() {});
                              await _refreshMenuOnly();
                            },
                          )
                              : null,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF6B00),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Done'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openProfileAndRestaurantSheet({bool isInitialSetup = false}) {
    final authProvider = context.read<AuthProvider>();
    final user = authProvider.currentUser!;

    final personalNameCtrl = TextEditingController(text: user.name);
    final personalPhoneCtrl = TextEditingController(text: user.phone ?? '');

    final restNameCtrl = TextEditingController(text: _restaurant?.restaurantName ?? '');
    final ssmCtrl = TextEditingController(text: _restaurant?.ssmNumber ?? '');
    final addressCtrl = TextEditingController(
      text: _restaurant?.address ?? (_mapLocations.first['label'] as String),
    );
    final restPhoneCtrl = TextEditingController(text: _restaurant?.phone ?? user.phone ?? '');

    double selectedLat = _restaurant?.latitude ?? (_mapLocations.first['lat'] as double);
    double selectedLng = _restaurant?.longitude ?? (_mapLocations.first['lng'] as double);

    String? licenseFileName = _restaurant?.businessLicenseUrl != null
        ? 'Existing License Uploaded'
        : null;
    Uint8List? licenseBytes;
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: !isInitialSetup,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isInitialSetup
                          ? 'Register Your Restaurant'
                          : 'Restaurant & Owner Profile',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),

                    const Text(
                      'Personal Details',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFF6B00)),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: personalNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Owner Full Name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: personalPhoneCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Personal Phone Number',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 18),

                    const Text(
                      'Restaurant Business Details',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFF6B00)),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: restNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Restaurant Name *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ssmCtrl,
                      decoration: const InputDecoration(
                        labelText: 'SSM Registration Number (e.g. 202601012345) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: restPhoneCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Restaurant Contact Phone *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),

                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: _mapLocations.any((m) => m['label'] == addressCtrl.text)
                          ? addressCtrl.text
                          : (_mapLocations.first['label'] as String),
                      decoration: const InputDecoration(
                        labelText: 'Select Google Maps Location',
                        prefixIcon: Icon(Icons.location_on, color: Color(0xFFFF6B00)),
                        border: OutlineInputBorder(),
                      ),
                      items: _mapLocations.map((loc) {
                        final label = loc['label'] as String;
                        return DropdownMenuItem<String>(
                          value: label,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          final found =
                          _mapLocations.firstWhere((m) => m['label'] == val);
                          setSheetState(() {
                            addressCtrl.text = found['label'] as String;
                            selectedLat = found['lat'] as double;
                            selectedLng = found['lng'] as double;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: addressCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Full Street Address (Editable)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),

                    OutlinedButton.icon(
                      icon: const Icon(Icons.upload_file, color: Color(0xFFFF6B00)),
                      label: Text(
                        licenseFileName ?? 'Upload Business License (PDF or Image) *',
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () async {
                        final files = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
                        );
                        if (files.isNotEmpty) {
                          final picked = files.first;
                          final bytes = await picked.readAsBytes();
                          setSheetState(() {
                            licenseFileName = picked.name;
                            licenseBytes = bytes;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 20),

                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF6B00),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                        if (restNameCtrl.text.trim().isEmpty ||
                            ssmCtrl.text.trim().isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Please fill in Restaurant Name and SSM Number.'),
                            ),
                          );
                          return;
                        }

                        setSheetState(() => isSaving = true);

                        try {
                          String? uploadedLicenseUrl =
                              _restaurant?.businessLicenseUrl;
                          if (licenseBytes != null && licenseFileName != null) {
                            uploadedLicenseUrl =
                            await _crudService.uploadBusinessLicense(
                              ownerId: user.userId,
                              fileName: licenseFileName!,
                              fileBytes: licenseBytes!,
                            );
                          }

                          await _crudService.updateOwnerProfile(
                            userId: user.userId,
                            name: personalNameCtrl.text,
                            phone: personalPhoneCtrl.text,
                          );
                          await authProvider.fetchUserProfile(user.userId);

                          await _crudService.upsertRestaurant(
                            restaurantId: _restaurant?.restaurantId,
                            ownerId: user.userId,
                            restaurantName: restNameCtrl.text,
                            address: addressCtrl.text,
                            phone: restPhoneCtrl.text,
                            latitude: selectedLat,
                            longitude: selectedLng,
                            ssmNumber: ssmCtrl.text,
                            businessLicenseUrl: uploadedLicenseUrl,
                          );

                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadOwnerData();
                        } catch (e) {
                          setSheetState(() => isSaving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Error saving: $e')),
                            );
                          }
                        }
                      },
                      child: isSaving
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Text(
                        'Save Details',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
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

  void _openMenuItemForm({MenuItemModel? existingItem}) {
    if (_restaurant == null) return;

    final nameCtrl = TextEditingController(text: existingItem?.foodName ?? '');
    final descCtrl = TextEditingController(text: existingItem?.description ?? '');
    final priceCtrl = TextEditingController(
      text: existingItem != null ? existingItem.price.toStringAsFixed(2) : '',
    );
    final tagsCtrl = TextEditingController(
      text: existingItem?.tags.join(', ') ?? 'Spicy, Budget-friendly',
    );

    List _addons = existingItem != null
        ? List.from(existingItem.addons)
        : [];

    String category = (existingItem != null &&
        _customCategories.contains(existingItem.category))
        ? existingItem.category
        : _customCategories.first;

    bool availability = existingItem?.availability ?? true;
    String? imageName;
    Uint8List? imageBytes;
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      existingItem == null ? 'Add Menu Item' : 'Update Menu Item',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Item Name (e.g. Nasi Lemak Ayam) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: category,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: _customCategories
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setSheetState(() => category = val);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Price (RM) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: tagsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'AI Tags (comma-separated, e.g. Spicy, Rice dishes)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.image, color: Color(0xFFFF6B00)),
                      label: Text(
                        imageName ?? 'Upload Food Photo (Optional)',
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () async {
                        final XFile? picked = await _imagePicker.pickImage(
                          source: ImageSource.gallery,
                          maxWidth: 800,
                          imageQuality: 75,
                        );
                        if (picked != null) {
                          final bytes = await picked.readAsBytes();
                          setSheetState(() {
                            imageName = picked.name;
                            imageBytes = bytes;
                          });
                        }
                      },
                    ),
                    if (existingItem != null)
                      SwitchListTile(
                        title: const Text('Available for Order'),
                        value: availability,
                        activeThumbColor: const Color(0xFFFF6B00),
                        onChanged: (val) => setSheetState(() => availability = val),
                      ),
                    const SizedBox(height: 16),
                    const Divider(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Variants & Add-Ons',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.add_circle_outline, color: Color(0xFFFF6B00)),
                          label: const Text('Add Option'),
                          onPressed: () {
                            final optNameCtrl = TextEditingController();
                            final optPriceCtrl = TextEditingController(text: '0.00');
                            showDialog(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                title: const Text('New Variant / Add-On'),
                                content: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextField(
                                      controller: optNameCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Name (e.g. Less Ice, Add Hotdog)',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    TextField(
                                      controller: optPriceCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: 'Extra Price RM (0 for free)',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ],
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(dCtx),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFFFF6B00),
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () {
                                      final n = optNameCtrl.text.trim();
                                      final p = double.tryParse(optPriceCtrl.text.trim()) ?? 0.0;
                                      if (n.isNotEmpty) {
                                        setSheetState(() {
                                          _addons.add({'name': n, 'price': p});
                                        });
                                      }
                                      Navigator.pop(dCtx);
                                    },
                                    child: const Text('Add'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    ..._addons.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final opt = entry.value;
                      final p = (opt['price'] as num?)?.toDouble() ?? 0.0;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(opt['name'].toString()),
                        subtitle: Text(p == 0 ? 'Free option' : '+ RM ${p.toStringAsFixed(2)}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () => setSheetState(() => _addons.removeAt(idx)),
                        ),
                      );
                    }),
                    const SizedBox(height: 12),

                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF6B00),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                        final price = double.tryParse(priceCtrl.text.trim());
                        if (nameCtrl.text.trim().isEmpty || price == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Enter a valid item name and price.'),
                            ),
                          );
                          return;
                        }

                        setSheetState(() => isSaving = true);
                        try {
                          final tagsList = tagsCtrl.text
                              .split(',')
                              .map((t) => t.trim())
                              .where((t) => t.isNotEmpty)
                              .toList();

                          String? uploadedUrl = existingItem?.imageUrl;
                          if (imageBytes != null && imageName != null) {
                            uploadedUrl = await _crudService.uploadFoodImage(
                              restaurantId: _restaurant!.restaurantId,
                              fileName: imageName!,
                              fileBytes: imageBytes!,
                            );
                          }

                          if (existingItem == null) {
                            await _crudService.addMenuItem(
                              restaurantId: _restaurant!.restaurantId,
                              foodName: nameCtrl.text,
                              description: descCtrl.text,
                              price: price,
                              category: category,
                              tags: tagsList,
                              imageUrl: uploadedUrl,
                              addons: _addons,
                            );
                          } else {
                            await _crudService.updateMenuItem(
                              menuId: existingItem.menuId,
                              foodName: nameCtrl.text,
                              description: descCtrl.text,
                              price: price,
                              category: category,
                              tags: tagsList,
                              availability: availability,
                              imageUrl: uploadedUrl,
                              addons: _addons,
                            );
                          }

                          if (ctx.mounted) Navigator.pop(ctx);
                          await _refreshMenuOnly();
                        } catch (e) {
                          setSheetState(() => isSaving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to save item: $e')),
                            );
                          }
                        }
                      },
                      child: isSaving
                          ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                          : Text(
                        existingItem == null ? 'Add to Menu' : 'Save Changes',
                        style: const TextStyle(fontWeight: FontWeight.bold),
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

  Widget _buildMenuItemCard(MenuItemModel item, Color primaryOrange) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: item.imageUrl != null
            ? ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            item.imageUrl!,
            width: 54,
            height: 54,
            fit: BoxFit.cover,
          ),
        )
            : Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: primaryOrange.withOpacity(0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.fastfood, color: primaryOrange),
        ),
        title: Text(
          item.foodName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${item.category} • RM ${item.price.toStringAsFixed(2)}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit, color: Colors.blue),
              onPressed: () => _openMenuItemForm(existingItem: item),
            ),
            IconButton(
              icon: const Icon(Icons.delete, color: Colors.red),
              onPressed: () async {
                await _crudService.deleteMenuItem(item.menuId);
                await _refreshMenuOnly();
              },
            ),
          ],
        ),
      ),
    );
  }

  // Grouped View when "All" is selected: combines same categories in custom order
  Widget _buildGroupedAllCategoriesList(Color primaryOrange) {
    if (_menuItems.isEmpty) {
      return const Center(
        child: Text('No menu items yet. Tap "+ Add Item" below.'),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
      children: _customCategories.map((cat) {
        final itemsInCat =
        _menuItems.where((m) => m.category == cat).toList();
        if (itemsInCat.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Row(
                children: [
                  Text(
                    cat,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: primaryOrange,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: primaryOrange.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${itemsInCat.length}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: primaryOrange,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...itemsInCat.map((item) => _buildMenuItemCard(item, primaryOrange)),
            const SizedBox(height: 6),
          ],
        );
      }).toList(),
    );
  }

  // ==========================================================
  // TAB 2: INCOMING ORDERS MANAGEMENT VIEW
  // ==========================================================
  Widget _buildIncomingOrdersTab(Color primaryOrange) {
    if (_isLoadingOrders) {
      return Center(child: CircularProgressIndicator(color: primaryOrange));
    }

    // Enforce latest incoming order on top
    final sortedOrders = List.from(_orders);
    sortedOrders.sort((a, b) {
      final dA = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final dB = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return dB.compareTo(dA);
    });

    final visibleOrders = _selectedOrderDate == null
        ? sortedOrders
        : sortedOrders
        .where((o) => _isSameDay(o['created_at'], _selectedOrderDate!))
        .toList();

    return Column(
      children: [
        // Daily Date Filter Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(Icons.calendar_today, size: 16, color: primaryOrange),
                  label: Text(
                    _selectedOrderDate == null
                        ? 'All Dates (Latest First)'
                        : 'Date: ${_selectedOrderDate!.day.toString().padLeft(2, '0')}/'
                        '${_selectedOrderDate!.month.toString().padLeft(2, '0')}/'
                        '${_selectedOrderDate!.year} (${visibleOrders.length})',
                  ),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _selectedOrderDate ?? DateTime.now(),
                      firstDate: DateTime(2024),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                    );
                    if (picked != null) {
                      setState(() => _selectedOrderDate = picked);
                    }
                  },
                ),
              ),
              if (_selectedOrderDate != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() => _selectedOrderDate = null),
                  child: const Text('Clear'),
                ),
              ],
            ],
          ),
        ),

        Expanded(
          child: visibleOrders.isEmpty
              ? RefreshIndicator(
            onRefresh: _refreshOrdersOnly,
            child: ListView(
              children: const [
                SizedBox(height: 120),
                Center(
                  child: Text(
                    'No orders found for this date.\nPull down to refresh.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black54, fontSize: 15),
                  ),
                ),
              ],
            ),
          )
              : RefreshIndicator(
            onRefresh: _refreshOrdersOnly,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: visibleOrders.length,
              itemBuilder: (_, idx) {
                final order = visibleOrders[idx];
                final orderId = (order['order_id'] ?? order['id']).toString();
                final status = (order['status'] ?? 'Placed').toString();
                final nextStatus = _nextStatus(status);
                final total = (order['total_amount'] as num?)?.toDouble() ??
                    (order['total_price'] as num?)?.toDouble() ??
                    0.0;
                final items = (order['order_items'] as List?) ?? [];
                final rating = order['customer_rating'] as int?;
                final comment = order['rating_comment'] as String?;
                final badgeColor = _statusColor(status);
                final dateText = _formatOrderDate(order['created_at']);

                return Card(
                  margin: const EdgeInsets.only(bottom: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Order #${orderId.length > 6 ? orderId.substring(0, 6) : orderId}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: badgeColor.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                status,
                                style: TextStyle(
                                  color: badgeColor,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (dateText.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            dateText,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          'Address: ${order['delivery_address'] ?? '-'}',
                          style: const TextStyle(fontSize: 13, color: Colors.black87),
                        ),
                        Text(
                          'Payment: ${order['payment_method'] ?? '-'}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        if (items.isNotEmpty) ...[
                          const Divider(height: 16),
                          ...items.map((it) {
                            final addons = (it['selected_addons'] ?? '').toString();
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text(
                                addons.isNotEmpty
                                    ? '• ${it['quantity'] ?? 1}x ${it['food_name'] ?? 'Item'} ($addons)'
                                    : '• ${it['quantity'] ?? 1}x ${it['food_name'] ?? 'Item'}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            );
                          }),
                        ],
                        const Divider(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'RM ${total.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: primaryOrange,
                              ),
                            ),
                            if (nextStatus != null)
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: primaryOrange,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () => _advanceOrderStatus(order),
                                child: Text(_nextActionLabel(status)),
                              )
                            else
                              const Row(
                                children: [
                                  Icon(Icons.check_circle,
                                      color: Colors.green, size: 18),
                                  SizedBox(width: 4),
                                  Text(
                                    'Delivered',
                                    style: TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (rating != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.star, color: Colors.amber, size: 16),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Customer rated $rating.0 ★${(comment != null && comment.isNotEmpty) ? ' — "$comment"' : ''}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    const primaryOrange = Color(0xFFFF6B00);

    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: primaryOrange)),
      );
    }

    if (_restaurant == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Restaurant Setup'),
          backgroundColor: primaryOrange,
          foregroundColor: Colors.white,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.store_mall_directory, size: 72, color: primaryOrange),
                const SizedBox(height: 16),
                const Text(
                  'Complete Your Restaurant Registration',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Submit your restaurant name, Google Maps location, SSM number, and business license (PDF/Image) to start selling.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryOrange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  ),
                  onPressed: () => _openProfileAndRestaurantSheet(isInitialSetup: true),
                  child: const Text('Fill Restaurant Details'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tabs = _filterTabs;
    final filteredMenu = _selectedCategory == 'All'
        ? _menuItems
        : _menuItems.where((m) => m.category == _selectedCategory).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(_restaurant!.restaurantName),
        backgroundColor: primaryOrange,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Switch to Customer Mode',
            icon: const Icon(Icons.shopping_bag_outlined),
            onPressed: () {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const HomeScreen()),
              );
            },
          ),
          IconButton(
            tooltip: 'Restaurant & Owner Profile',
            icon: const Icon(Icons.account_circle),
            onPressed: () => _openProfileAndRestaurantSheet(),
          ),
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await context.read<AuthProvider>().logout();
              if (context.mounted) {
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(builder: (_) => const AuthScreen()),
                );
              }
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: [
            const Tab(icon: Icon(Icons.restaurant_menu), text: 'Menu'),
            Tab(
              icon: const Icon(Icons.receipt_long),
              text: _activeOrdersCount > 0
                  ? 'Orders ($_activeOrdersCount)'
                  : 'Orders',
            ),
          ],
        ),
      ),
      floatingActionButton: _tabController.index == 0
          ? FloatingActionButton.extended(
        backgroundColor: primaryOrange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add Item'),
        onPressed: () => _openMenuItemForm(),
      )
          : null,
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            color: const Color(0xFFFFF3EB),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SSM: ${_restaurant!.ssmNumber ?? 'N/A'}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _restaurant!.address,
                        style: const TextStyle(fontSize: 12, color: Colors.black54),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  icon: const Icon(Icons.bar_chart, size: 18),
                  label: const Text('Sales Report'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryOrange,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SalesReportScreen(
                          restaurantId: _restaurant!.restaurantId,
                          restaurantName: _restaurant!.restaurantName,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // TAB 1: MENU MANAGEMENT
                Column(
                  children: [
                    SizedBox(
                      height: 54,
                      child: Row(
                        children: [
                          Expanded(
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              itemCount: tabs.length,
                              itemBuilder: (_, idx) {
                                final cat = tabs[idx];
                                final isSelected = _selectedCategory == cat;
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
                                    ),
                                    onSelected: (_) =>
                                        setState(() => _selectedCategory = cat),
                                  ),
                                );
                              },
                            ),
                          ),
                          IconButton(
                            tooltip: 'Manage & Reorder Categories',
                            icon: const Icon(Icons.tune, color: primaryOrange),
                            onPressed: _openManageCategoriesSheet,
                          ),

                          IconButton(
                            tooltip: 'Variants & Add-Ons',
                            icon: const Icon(Icons.playlist_add_check, color: primaryOrange),
                            onPressed: _openOptionGroupsManager,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _selectedCategory == 'All'
                          ? _buildGroupedAllCategoriesList(primaryOrange)
                          : filteredMenu.isEmpty
                          ? const Center(
                        child: Text(
                          'No menu items in this category. Tap "+ Add Item" below.',
                        ),
                      )
                          : ListView.builder(
                        padding:
                        const EdgeInsets.fromLTRB(16, 4, 16, 80),
                        itemCount: filteredMenu.length,
                        itemBuilder: (_, idx) => _buildMenuItemCard(
                            filteredMenu[idx], primaryOrange),
                      ),
                    ),
                  ],
                ),

                // TAB 2: INCOMING ORDERS
                _buildIncomingOrdersTab(primaryOrange),
              ],
            ),
          ),
        ],
      ),
    );
  }
}