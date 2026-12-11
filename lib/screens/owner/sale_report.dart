import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class SalesReportScreen extends StatefulWidget {
  final String restaurantId;
  final String restaurantName;

  const SalesReportScreen({
    super.key,
    required this.restaurantId,
    required this.restaurantName,
  });

  @override
  State<SalesReportScreen> createState() => _SalesReportScreenState();
}

class _SalesReportScreenState extends State<SalesReportScreen> {
  final SupabaseClient _supabase = Supabase.instance.client;

  String _filterType = 'Month'; // 'Day', 'Month', 'Year'
  DateTime _selectedDate = DateTime.now();
  bool _isLoading = true;
  List<dynamic> _orders = [];

  @override
  void initState() {
    super.initState();
    _fetchSalesData();
  }

  Future<void> _fetchSalesData() async {
    setState(() => _isLoading = true);

    DateTime start;
    DateTime end;

    if (_filterType == 'Day') {
      start = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
      end = start.add(const Duration(days: 1));
    } else if (_filterType == 'Month') {
      start = DateTime(_selectedDate.year, _selectedDate.month, 1);
      end = DateTime(_selectedDate.year, _selectedDate.month + 1, 1);
    } else {
      start = DateTime(_selectedDate.year, 1, 1);
      end = DateTime(_selectedDate.year + 1, 1, 1);
    }

    try {
      final data = await _supabase
          .from('orders')
          .select('*, users!customer_id(name), order_items(*)')
          .eq('restaurant_id', widget.restaurantId)
          .neq('status', 'Refunded')
          .neq('status', 'Cancelled')
          .gte('created_at', start.toIso8601String())
          .lt('created_at', end.toIso8601String())
          .order('created_at', ascending: true);

      setState(() {
        _orders = data;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
      _fetchSalesData();
    }
  }

  Future<void> _exportSalesCsv(
      String periodLabel,
      double grossSales,
      double platformFee,
      double netEarnings,
      ) async {
    if (_orders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No sales records to export for this period.')),
      );
      return;
    }

    final buffer = StringBuffer();
    buffer.writeln('Restaurant,${widget.restaurantName}');
    buffer.writeln('Report Type,$_filterType ($periodLabel)');
    buffer.writeln('');
    buffer.writeln('Order ID,Date & Time,Customer,Items,Payment,Status,Gross Sales (RM),Snackzy Fee 20% (RM),Net Earnings (RM)');

    for (final o in _orders) {
      final orderId = (o['order_id'] ?? o['id'] ?? '').toString();
      final dt = DateTime.tryParse(o['created_at']?.toString() ?? '')?.toLocal();
      final dateStr = dt != null
          ? '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}'
          : '';
      final customer = (o['users']?['name'] ?? 'Customer').toString().replaceAll(',', ' ');
      final itemsList = (o['order_items'] as List?) ?? [];
      final itemsText = itemsList
          .map((i) {
        final addons = (i['selected_addons'] ?? '').toString();
        return addons.isNotEmpty
            ? '${i['quantity']}x ${i['food_name']} ($addons)'
            : '${i['quantity']}x ${i['food_name']}';
      })
          .join(' | ')
          .replaceAll(',', ';');

      final sub = (o['subtotal'] as num?)?.toDouble() ?? 0.0;
      final fee = sub * 0.20;
      final net = sub - fee;

      buffer.writeln(
        '$orderId,$dateStr,$customer,$itemsText,${o['payment_method'] ?? ''},${o['status'] ?? ''},'
            '${sub.toStringAsFixed(2)},${fee.toStringAsFixed(2)},${net.toStringAsFixed(2)}',
      );
    }

    buffer.writeln('');
    buffer.writeln(',,,,,TOTAL,${grossSales.toStringAsFixed(2)},${platformFee.toStringAsFixed(2)},${netEarnings.toStringAsFixed(2)}');

    final dir = await getTemporaryDirectory();
    final safeLabel = periodLabel.replaceAll('/', '-').replaceAll(' ', '_');
    final file = File('${dir.path}/Snackzy_${_filterType}_Sales_$safeLabel.csv');
    await file.writeAsString(buffer.toString());

    await Share.shareXFiles(
      [XFile(file.path)],
      subject: '${widget.restaurantName} - $_filterType Sales Report ($periodLabel)',
    );
  }

  @override
  Widget build(BuildContext context) {
    const primaryOrange = Color(0xFFFF6B00);

    double grossSales = 0;
    for (var o in _orders) {
      grossSales += (o['subtotal'] as num?)?.toDouble() ?? 0.0;
    }
    final platformFee = grossSales * 0.20; // 20% Snackzy SME commission model
    final netEarnings = grossSales - platformFee;

    String periodLabel;
    if (_filterType == 'Day') {
      periodLabel = '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';
    } else if (_filterType == 'Month') {
      periodLabel = 'Month ${_selectedDate.month}/${_selectedDate.year}';
    } else {
      periodLabel = 'Year ${_selectedDate.year}';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales Report'),
        backgroundColor: primaryOrange,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.file_download),
            tooltip: 'Export CSV / Excel',
            onPressed: () => _exportSalesCsv(
              periodLabel,
              grossSales,
              platformFee,
              netEarnings,
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: ['Day', 'Month', 'Year'].map((type) {
                final selected = _filterType == type;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Center(child: Text(type)),
                      selected: selected,
                      selectedColor: primaryOrange,
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : Colors.black87,
                        fontWeight: FontWeight.bold,
                      ),
                      onSelected: (_) {
                        setState(() => _filterType = type);
                        _fetchSalesData();
                      },
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today, color: primaryOrange),
              label: Text('Selected Period: $periodLabel (Tap to Change)'),
              onPressed: _pickDate,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _statCard('Orders', '${_orders.length}', Colors.blue),
                const SizedBox(width: 8),
                _statCard('Gross Sales', 'RM ${grossSales.toStringAsFixed(2)}', primaryOrange),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _statCard('Snackzy Fee (20%)', '-RM ${platformFee.toStringAsFixed(2)}', Colors.red),
                const SizedBox(width: 8),
                _statCard('Net Earnings', 'RM ${netEarnings.toStringAsFixed(2)}', Colors.green),
              ],
            ),
            const SizedBox(height: 20),
            const Text(
              'Revenue Trend',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _orders.isEmpty
                  ? const Center(child: Text('No completed orders in this period.'))
                  : BarChart(
                BarChartData(
                  borderData: FlBorderData(show: false),
                  titlesData: const FlTitlesData(
                    topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  barGroups: List.generate(_orders.length, (i) {
                    final amount =
                        (_orders[i]['subtotal'] as num?)?.toDouble() ?? 0.0;
                    return BarChartGroupData(
                      x: i + 1,
                      barRods: [
                        BarChartRodData(
                          toY: amount,
                          color: primaryOrange,
                          width: 16,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String title, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }
}