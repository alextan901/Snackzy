import 'package:supabase_flutter/supabase_flutter.dart';

class OrderService {
  final SupabaseClient _supabase = Supabase.instance.client;

  // Fetch all incoming orders for a specific restaurant (newest first)
  Future<List> getRestaurantOrders(String restaurantId) async {
    final res = await _supabase
        .from('orders')
        .select('*, users!customer_id(name, phone), order_items(*)')
        .eq('restaurant_id', restaurantId)
        .order('created_at', ascending: false);
    return List.from(res);
  }

  // Safe multi-owner order status update (prevents cross-restaurant modification)
  Future<void> updateOrderStatus({
    required String orderId,
    required String restaurantId,
    required String newStatus,
  }) async {
    await _supabase
        .from('orders')
        .update({'status': newStatus})
        .eq('order_id', orderId)
        .eq('restaurant_id', restaurantId);
  }
}