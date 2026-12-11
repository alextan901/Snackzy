import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/customer_service.dart';

DateTime? _selectedFilterDate;

String formatOrderDateTime(dynamic rawDate) {
  if (rawDate == null) return 'Unknown Date';
  final dt = DateTime.tryParse(rawDate.toString())?.toLocal();
  if (dt == null) return rawDate.toString();

  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  final day = dt.day.toString().padLeft(2, '0');
  final month = months[dt.month - 1];
  final year = dt.year;
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final minute = dt.minute.toString().padLeft(2, '0');
  final amPm = dt.hour >= 12 ? 'PM' : 'AM';

  return '$day $month $year, $hour12:$minute $amPm';
}

bool isSameDay(dynamic rawDate, DateTime selectedDay) {
  final dt = DateTime.tryParse(rawDate?.toString() ?? '')?.toLocal();
  if (dt == null) return false;
  return dt.year == selectedDay.year &&
      dt.month == selectedDay.month &&
      dt.day == selectedDay.day;
}

class OrderTrackingScreen extends StatefulWidget {
  const OrderTrackingScreen({super.key});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  final CustomerService _customerService = CustomerService();
  bool _isLoading = true;
  List _orders = [];

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  Future<void> _loadOrders() async {
    setState(() => _isLoading = true);
    try {
      final user = context.read<AuthProvider>().currentUser!;
      final orders = await _customerService.getCustomerOrders(user.userId);
      if (mounted) {
        setState(() {
          _orders = orders;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load orders: $e')),
        );
      }
    }
  }

  int _statusStepIndex(String status) {
    final s = status.toLowerCase();
    if (s.contains('complet') || s.contains('deliver')) return 3;
    if (s.contains('way') || s.contains('out')) return 2;
    if (s.contains('prepar') || s.contains('cook')) return 1;
    return 0; // Pending / Placed
  }

  void _openRatingDialog(dynamic order) {
    int selectedStars = 5;
    final commentCtrl = TextEditingController();
    bool isSubmitting = false;

    final restaurant = order['restaurants'] as Map?;
    final restName = restaurant?['restaurant_name'] ?? 'Restaurant';
    final restId = order['restaurant_id'].toString();
    final orderId = (order['order_id'] ?? order['id']).toString();

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text('Rate $restName'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Tap a star to rate your order (1.0 – 5.0 ★)',
                    style: TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(5, (idx) {
                      final starVal = idx + 1;
                      return IconButton(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        constraints: const BoxConstraints(),
                        icon: Icon(
                          starVal <= selectedStars
                              ? Icons.star
                              : Icons.star_border,
                          color: Colors.amber,
                          size: 36,
                        ),
                        onPressed: () {
                          setDialogState(() => selectedStars = starVal);
                        },
                      );
                    }),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$selectedStars.0 / 5.0 ★',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFFFF6B00),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: commentCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Review comment (optional)',
                      hintText: 'e.g. Hot food and fast rider!',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFF6B00),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                    setDialogState(() => isSubmitting = true);
                    try {
                      await _customerService.submitOrderRating(
                        orderId: orderId,
                        restaurantId: restId,
                        stars: selectedStars,
                        comment: commentCtrl.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                      await _loadOrders();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Thank you! Restaurant rating updated.'),
                            backgroundColor: Color(0xFFFF6B00),
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => isSubmitting = false);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Rating failed: $e')),
                        );
                      }
                    }
                  },
                  child: isSubmitting
                      ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                      : const Text('Submit Rating'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildStatusTracker(String status) {
    final activeStep = _statusStepIndex(status);
    const steps = ['Placed', 'Preparing', 'On the Way', 'Completed'];
    const primaryOrange = Color(0xFFFF6B00);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: List.generate(steps.length, (i) {
          final isDone = i <= activeStep;
          return Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    if (i > 0)
                      Expanded(
                        child: Container(
                          height: 3,
                          color: isDone ? primaryOrange : Colors.grey.shade300,
                        ),
                      ),
                    CircleAvatar(
                      radius: 11,
                      backgroundColor:
                      isDone ? primaryOrange : Colors.grey.shade300,
                      child: Icon(
                        isDone ? Icons.check : Icons.circle,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                    if (i < steps.length - 1)
                      Expanded(
                        child: Container(
                          height: 3,
                          color: (i + 1) <= activeStep
                              ? primaryOrange
                              : Colors.grey.shade300,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  steps[i],
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: isDone ? FontWeight.bold : FontWeight.normal,
                    color: isDone ? primaryOrange : Colors.black45,
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildOrderCard(dynamic order) {
    const primaryOrange = Color(0xFFFF6B00);
    final restaurant = order['restaurants'] as Map?;
    final restName = restaurant?['restaurant_name'] ?? 'Restaurant';
    final status = (order['status'] ?? 'Completed').toString();
    final total = (order['total_amount'] as num?)?.toDouble() ??
        (order['total_price'] as num?)?.toDouble() ??
        0.0;
    final existingRating = order['customer_rating'] as int?;
    final comment = order['rating_comment'] as String?;
    final items = (order['order_items'] as List?) ?? [];
    final orderDateText =
    formatOrderDateTime(order['created_at'] ?? order['order_date']);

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
                Expanded(
                  child: Text(
                    restName,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            _buildStatusTracker(status),
            Text(
              'Deliver to: ${order['delivery_address'] ?? '-'}',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 2),
            Text(
              'Payment: ${order['payment_method'] ?? '-'}',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 2),
            Text(
              'Order Date: $orderDateText',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (items.isNotEmpty) ...[
              const Divider(height: 16),
              ...items.map((it) {
                final foodName = it['food_name'] ?? 'Item';
                final qty = it['quantity'] ?? 1;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• ${qty}x $foodName',
                    style: const TextStyle(fontSize: 13),
                  ),
                );
              }),
            ],
            const Divider(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Total: RM ${total.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: primaryOrange,
                  ),
                ),
                existingRating != null
                    ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.star,
                          color: Colors.amber, size: 16),
                      const SizedBox(width: 4),
                      Text(
                        'Rated $existingRating.0 ★',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                )
                    : ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryOrange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.star_rate, size: 18),
                  label: const Text('Rate Order'),
                  onPressed: () => _openRatingDialog(order),
                ),
              ],
            ),
            if (comment != null && comment.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Your review: "$comment"',
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: Colors.black54,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sortedOrders = List.from(_orders);
    sortedOrders.sort((a, b) {
      final dateA = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final dateB = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return dateB.compareTo(dateA); // Latest order on top
    });

    final filteredOrders = _selectedFilterDate == null
        ? sortedOrders
        : sortedOrders
        .where((o) => isSameDay(o['created_at'], _selectedFilterDate!))
        .toList();

    final currentOrders = filteredOrders.where((o) {
      final s = (o['status'] ?? '').toString().toLowerCase();
      return !s.contains('complet') &&
          !s.contains('deliver') &&
          !s.contains('cancel');
    }).toList();

    final completedOrders = filteredOrders.where((o) {
      final s = (o['status'] ?? '').toString().toLowerCase();
      return s.contains('complet') ||
          s.contains('deliver') ||
          s.contains('cancel');
    }).toList();

    const primaryOrange = Color(0xFFFF6B00);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'My Orders & Tracking',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: primaryOrange,
          foregroundColor: Colors.white,
          bottom: TabBar(
            indicatorColor: Colors.white,
            indicatorWeight: 3,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            labelStyle: const TextStyle(fontWeight: FontWeight.bold),
            tabs: [
              Tab(text: 'Current (${currentOrders.length})'),
              Tab(text: 'Completed (${completedOrders.length})'),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(
            child: CircularProgressIndicator(color: primaryOrange))
            : TabBarView(
          children: [
            // LEFT TAB: CURRENT ORDERS
            currentOrders.isEmpty
                ? const Center(
              child: Text(
                'No current orders.\nActive orders will appear here!',
                textAlign: TextAlign.center,
                style:
                TextStyle(color: Colors.black54, fontSize: 15),
              ),
            )
                : RefreshIndicator(
              onRefresh: _loadOrders,
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: currentOrders.length,
                itemBuilder: (_, index) =>
                    _buildOrderCard(currentOrders[index]),
              ),
            ),

            // RIGHT TAB: COMPLETED ORDERS
            completedOrders.isEmpty
                ? const Center(
              child: Text(
                'No completed orders yet.',
                textAlign: TextAlign.center,
                style:
                TextStyle(color: Colors.black54, fontSize: 15),
              ),
            )
                : RefreshIndicator(
              onRefresh: _loadOrders,
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: completedOrders.length,
                itemBuilder: (_, index) =>
                    _buildOrderCard(completedOrders[index]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}