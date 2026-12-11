import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:geocoding/geocoding.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class CustomerService {
  final SupabaseClient _supabase = Supabase.instance.client;

  // 1. Fetch all restaurants along with their menu items
  Future<List> getRestaurantsWithMenus() async {
    final res = await _supabase
        .from('restaurants')
        .select('*, menus(*)')
        .order('rating', ascending: false);
    return res as List;
  }

  // 2. Top 10 highest-rated restaurants
  List getTop10Restaurants(List allRestaurants) {
    final sorted = List.from(allRestaurants);
    sorted.sort((a, b) {
      final rA = (a['rating'] as num?)?.toDouble() ?? 0.0;
      final rB = (b['rating'] as num?)?.toDouble() ?? 0.0;
      return rB.compareTo(rA);
    });
    return sorted.take(10).toList();
  }

  // 3. Filter restaurants by cuisine / menu category preference
  List analyzeByCuisinePreference(
      List allRestaurants,
      String preference,
      ) {
    if (preference == 'All' || preference.trim().isEmpty) {
      return allRestaurants;
    }
    final query = preference.toLowerCase();
    return allRestaurants.where((rest) {
      final name = (rest['restaurant_name'] ?? '').toString().toLowerCase();
      if (name.contains(query)) return true;

      final menus = (rest['menus'] as List?) ?? [];
      return menus.any((m) {
        final cat = (m['category'] ?? '').toString().toLowerCase();
        final food = (m['food_name'] ?? '').toString().toLowerCase();
        final tags = (m['tags'] as List?)
            ?.map((t) => t.toString().toLowerCase())
            .join(' ') ??
            '';
        return cat.contains(query) ||
            food.contains(query) ||
            tags.contains(query);
      });
    }).toList();
  }

  // 4. Upload customer profile avatar to Supabase Storage
  Future<String> uploadCustomerAvatar({
    required String userId,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    final path =
        'avatars/$userId/${DateTime.now().millisecondsSinceEpoch}_$fileName';
    await _supabase.storage.from('avatars').uploadBinary(
      path,
      fileBytes,
      fileOptions: const FileOptions(upsert: true),
    );
    return _supabase.storage.from('avatars').getPublicUrl(path);
  }

  // 5. Update customer profile details
  Future<void> updateCustomerProfile({
    required String userId,
    required String name,
    String? phone,
    String? profileImageUrl,
  }) async {
    await _supabase.from('users').update({
      'name': name.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (profileImageUrl != null) 'profile_image_url': profileImageUrl,
    }).eq('user_id', userId);
  }

  // Fetch customer's saved addresses list from users table
  Future<List> getSavedAddresses(String userId) async {
    final res = await _supabase
        .from('users')
        .select('saved_addresses')
        .eq('user_id', userId)
        .maybeSingle();

    final rawList = (res?['saved_addresses'] as List?) ?? [];
    return rawList.map((e) {
      final map = Map<String, dynamic>.from(e as Map);
      return {
        'label': (map['label'] ?? 'Address').toString(),
        'address': (map['address'] ?? '').toString(),
      };
    }).toList();
  }

  // Save updated list of addresses back to users table
  Future<void> saveCustomerAddresses({
    required String userId,
    required List addresses,
  }) async {
    await _supabase.from('users').update({
      'saved_addresses': addresses,
    }).eq('user_id', userId);
  }

  // 6. Check 12km delivery distance (Route-line via OSRM, fallback to Haversine)
  Future<double> checkDeliveryDistanceKm({
    required String fullAddress,
    double? restaurantLat,
    double? restaurantLng,
    double maxRadiusKm = 12.0,
  }) async {
    if (restaurantLat == null || restaurantLng == null) return 3.5;

    final coords = await _geocodeAddress(fullAddress);
    final double customerLat = coords['lat']!;
    final double customerLng = coords['lng']!;

    final double distanceKm = await _getRouteDistanceKm(
      restaurantLat,
      restaurantLng,
      customerLat,
      customerLng,
    );

    if (distanceKm > maxRadiusKm) {
      throw Exception(
        'Out of Delivery Zone: Your address is ${distanceKm.toStringAsFixed(1)} km away '
            '(maximum delivery radius is ${maxRadiusKm.toStringAsFixed(0)} km). '
            'Please choose a closer restaurant or update your delivery address.',
      );
    }
    return distanceKm;
  }

  // Resolve customer's address into {lat, lng} once for HomeScreen badges
  Future getAddressCoordinates(String fullAddress) async {
    if (fullAddress.trim().isEmpty) return null;
    try {
      return await _geocodeAddress(fullAddress);
    } catch (_) {
      return null;
    }
  }

  // Fast estimated road distance (Haversine * 1.25 road factor) for restaurant list cards
  double estimateRoadDistanceKm({
    required double lat1,
    required double lng1,
    required double lat2,
    required double lng2,
  }) {
    const double earthRadiusKm = 6371.0;
    final double dLat = (lat2 - lat1) * pi / 180.0;
    final double dLng = (lng2 - lng1) * pi / 180.0;
    final double a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLng / 2) *
            sin(dLng / 2);
    final double c = 2 * atan2(sqrt(a), sqrt(1 - a));
    // Multiply straight-line distance by 1.25 to closely match OSRM driving roads
    return (earthRadiusKm * c) * 1.25;
  }

  // Geocodes a Malaysian address into {lat, lng}
  Future _geocodeAddress(String fullAddress) async {
    try {
      final locations = await locationFromAddress('$fullAddress, Malaysia');
      if (locations.isNotEmpty) {
        return {
          'lat': locations.first.latitude,
          'lng': locations.first.longitude,
        };
      }
    } catch (_) {
      // Fallback to OpenStreetMap Nominatim
    }

    final uri = Uri.parse(
      'https://nominatim.openstreetmap.org/search?q=${Uri.encodeComponent('$fullAddress, Malaysia')}&format=json&limit=1',
    );
    final res = await http.get(uri, headers: {'User-Agent': 'SnackzyApp/1.0'});

    if (res.statusCode == 200) {
      final list = jsonDecode(res.body) as List<dynamic>;
      if (list.isNotEmpty) {
        return {
          'lat': double.parse(list.first['lat'].toString()),
          'lng': double.parse(list.first['lon'].toString()),
        };
      }
    }
    throw Exception(
      'Could not locate "$fullAddress". Please enter a valid street name and postcode.',
    );
  }

  // Calculates actual road driving distance via OSRM, with Haversine fallback
  Future <double> _getRouteDistanceKm(
      double lat1,
      double lng1,
      double lat2,
      double lng2,
      ) async {
    try {
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/$lng1,$lat1;$lng2,$lat2?overview=false',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final routes = data['routes'] as List<dynamic>?;
        if (routes != null && routes.isNotEmpty) {
          final meters = (routes.first['distance'] as num).toDouble();
          return meters / 1000.0;
        }
      }
    } catch (_) {
      // Fallback to Haversine straight-line distance
    }

    const double earthRadiusKm = 6371.0;
    final double dLat = (lat2 - lat1) * pi / 180.0;
    final double dLng = (lng2 - lng1) * pi / 180.0;
    final double a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLng / 2) *
            sin(dLng / 2);
    final double c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadiusKm * c;
  }

  // 7. Place a new order & insert order items (including selected variants/add-ons)
  Future<void> placeOrder({
    required String customerId,
    required String restaurantId,
    required double subtotal,
    required double deliveryFee,
    required String deliveryAddress,
    required String paymentMethod,
    required List cartItems,
  }) async {
    final grandTotal = subtotal + deliveryFee;

    final orderRes = await _supabase
        .from('orders')
        .insert({
      'customer_id': customerId,
      'user_id': customerId,
      'restaurant_id': restaurantId,
      'subtotal': subtotal,
      'delivery_fee': deliveryFee,
      'total_amount': grandTotal,
      'delivery_address': deliveryAddress,
      'payment_method': paymentMethod,
      'status': 'Placed',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    })
        .select()
        .single();

    final orderId = orderRes['order_id'] ?? orderRes['id'];

    final itemsPayload = cartItems.map((item) {
      return {
        'order_id': orderId,
        'menu_id': item['menu_id'],
        'food_name': item['food_name'],
        'price': item['price'],
        'quantity': item['quantity'],
        'selected_addons': item['selected_addons'] ?? '',
      };
    }).toList();

    if (itemsPayload.isNotEmpty) {
      await _supabase.from('order_items').insert(itemsPayload);
    }
  }

  // 8. Fetch all orders for the logged-in customer (newest first)
  Future<List> getCustomerOrders(String customerId) async {
    final res = await _supabase
        .from('orders')
        .select(
        '*, restaurants(restaurant_id, restaurant_name, address), order_items(*)')
        .or('customer_id.eq.$customerId,user_id.eq.$customerId')
        .order('created_at', ascending: false);
    return res as List;
  }

  // 9. Submit 1-5 star rating on an order
  Future<void> submitOrderRating({
    required String orderId,
    required String restaurantId,
    required int stars,
    String? comment,
  }) async {
    await _supabase.from('orders').update({
      'customer_rating': stars,
      if (comment != null && comment.trim().isNotEmpty)
        'rating_comment': comment.trim(),
    }).eq('order_id', orderId);
  }


}
