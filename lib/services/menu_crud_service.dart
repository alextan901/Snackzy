import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/restaurant_model.dart';
import '../models/menu_item_model.dart';

class MenuCrudService {
  final SupabaseClient _supabase = Supabase.instance.client;

  // Fetch the restaurant owned by the current user
  Future<RestaurantModel?> getMyRestaurant(String ownerId) async {
    final data = await _supabase
        .from('restaurants')
        .select()
        .eq('owner_id', ownerId)
        .maybeSingle();

    if (data == null) return null;
    return RestaurantModel.fromJson(data);
  }

  // Upload Business License (PDF or Image) and return public URL
  Future<String> uploadBusinessLicense({
    required String ownerId,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    final path = '$ownerId/${DateTime.now().millisecondsSinceEpoch}_$fileName';
    await _supabase.storage.from('business-licenses').uploadBinary(
      path,
      fileBytes,
      fileOptions: const FileOptions(upsert: true),
    );
    return _supabase.storage.from('business-licenses').getPublicUrl(path);
  }

  // Upload Food Image and return public URL
  Future<String> uploadFoodImage({
    required String restaurantId,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    final path = '$restaurantId/${DateTime.now().millisecondsSinceEpoch}_$fileName';
    await _supabase.storage.from('menu-images').uploadBinary(
      path,
      fileBytes,
      fileOptions: const FileOptions(upsert: true),
    );
    return _supabase.storage.from('menu-images').getPublicUrl(path);
  }

  // Register or Update Restaurant Details (FR 6)
  Future<RestaurantModel> upsertRestaurant({
    String? restaurantId,
    required String ownerId,
    required String restaurantName,
    required String address,
    required String phone,
    required double latitude,
    required double longitude,
    required String ssmNumber,
    String? businessLicenseUrl,
    String cuisineType = 'Malaysian',
    bool isHalal = true,
  }) async {
    final payload = {
      'owner_id': ownerId,
      'restaurant_name': restaurantName.trim(),
      'address': address.trim(),
      'phone': phone.trim(),
      'latitude': latitude,
      'longitude': longitude,
      'ssm_number': ssmNumber.trim(),
      if (businessLicenseUrl != null) 'business_license_url': businessLicenseUrl,
      'cuisine_type': cuisineType,
      'is_halal': isHalal,
    };

    final response = restaurantId == null
        ? await _supabase.from('restaurants').insert(payload).select().single()
        : await _supabase
        .from('restaurants')
        .update(payload)
        .eq('restaurant_id', restaurantId)
        .select()
        .single();

    return RestaurantModel.fromJson(response);
  }

  // Update Personal Owner Profile (Name & Phone)
  Future<void> updateOwnerProfile({
    required String userId,
    required String name,
    required String phone,
  }) async {
    await _supabase.from('users').update({
      'name': name.trim(),
      'phone': phone.trim(),
    }).eq('user_id', userId);
  }

  // READ Menu Items for a Restaurant
  Future<List<MenuItemModel>> getMenuItems(String restaurantId) async {
    final data = await _supabase
        .from('menus')
        .select()
        .eq('restaurant_id', restaurantId)
        .order('created_at', ascending: false);

    return (data as List).map((e) => MenuItemModel.fromJson(e)).toList();
  }

  // CREATE Menu Item (FR 7)
  Future<void> addMenuItem({
    required String restaurantId,
    required String foodName,
    required String description,
    required double price,
    required String category,
    required List<String> tags,
    List<dynamic> addons = const [],
    String? imageUrl,
  }) async {
    await _supabase.from('menus').insert({
      'restaurant_id': restaurantId,
      'food_name': foodName.trim(),
      'description': description.trim(),
      'price': price,
      'category': category,
      'tags': tags,
      'image_url': imageUrl,
      'availability': true,
      'addons': addons,
    });
  }

  // UPDATE Menu Item (FR 7)
  Future<void> updateMenuItem({
    required String menuId,
    required String foodName,
    required String description,
    required double price,
    required String category,
    required List<String> tags,
    required bool availability,
    List<dynamic> addons = const [],
    String? imageUrl,
  }) async {
    await _supabase.from('menus').update({
      'food_name': foodName.trim(),
      'description': description.trim(),
      'price': price,
      'category': category,
      'tags': tags,
      'availability': availability,
      if (imageUrl != null) 'image_url': imageUrl,
      'addons': addons,
    }).eq('menu_id', menuId);
  }

  // DELETE Menu Item (FR 7)
  Future<void> deleteMenuItem(String menuId) async {
    await _supabase.from('menus').delete().eq('menu_id', menuId);
  }

  // 1. Fetch all reusable Variant & Add-On groups for this restaurant
  Future<List> getOptionGroups(String restaurantId) async {
    final res = await _supabase
        .from('menu_option_groups')
        .select('*, menu_item_option_links(menu_id)')
        .eq('restaurant_id', restaurantId)
        .order('created_at', ascending: true);
    return List.from(res);
  }

  // 2. Create or update a reusable Option Group + link selected menu_ids
  Future<void> saveOptionGroup({
    String? groupId,
    required String restaurantId,
    required String groupName,
    required String groupType, // 'variant' or 'addon'
    required List options, // [{'name': 'Less Ice', 'price': 0.0}, ...]
    required List linkedMenuIds,
  }) async {
    String targetGroupId = groupId ?? '';

    if (targetGroupId.isEmpty) {
      final inserted = await _supabase
          .from('menu_option_groups')
          .insert({
        'restaurant_id': restaurantId,
        'group_name': groupName.trim(),
        'group_type': groupType,
        'options': options,
      })
          .select('group_id')
          .single();
      targetGroupId = inserted['group_id'].toString();
    } else {
      await _supabase.from('menu_option_groups').update({
        'group_name': groupName.trim(),
        'group_type': groupType,
        'options': options,
      }).eq('group_id', targetGroupId);
    }

    // Sync linked menu items
    await _supabase
        .from('menu_item_option_links')
        .delete()
        .eq('group_id', targetGroupId);

    if (linkedMenuIds.isNotEmpty) {
      final rows = linkedMenuIds
          .map((mId) => {'menu_id': mId.toString(), 'group_id': targetGroupId})
          .toList();
      await _supabase.from('menu_item_option_links').insert(rows);
    }
  }

  // 3. Delete a reusable Option Group
  Future<void> deleteOptionGroup(String groupId) async {
    await _supabase.from('menu_option_groups').delete().eq('group_id', groupId);
  }

  // 4. Fetch all Variants & Add-On groups attached to a specific menu item (used by Customer)
  Future<List> getGroupsForMenuItem(String menuId) async {
    final res = await _supabase
        .from('menu_item_option_links')
        .select('menu_option_groups(*)')
        .eq('menu_id', menuId);

    final List groups = [];
    for (final row in res) {
      if (row['menu_option_groups'] != null) {
        groups.add(row['menu_option_groups']);
      }
    }
    return groups;
  }
}