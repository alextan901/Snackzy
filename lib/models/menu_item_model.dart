class MenuItemModel {
  final String menuId;
  final String restaurantId;
  final String foodName;
  final String description;
  final double price;
  final String category;
  final List<String> tags;
  final String? imageUrl;
  final bool availability;
  final List<dynamic> addons;

  MenuItemModel({
    required this.menuId,
    required this.restaurantId,
    required this.foodName,
    required this.description,
    required this.price,
    required this.category,
    this.tags = const [],
    this.imageUrl,
    this.availability = true,
    this.addons = const [],
  });

  factory MenuItemModel.fromJson(Map<String, dynamic> json) {
    return MenuItemModel(
      menuId: json['menu_id'] as String,
      restaurantId: json['restaurant_id'] as String,
      foodName: json['food_name'] as String,
      description: json['description'] as String? ?? '',
      price: (json['price'] as num).toDouble(),
      category: json['category'] as String? ?? 'Food',
      tags: json['tags'] != null ? List<String>.from(json['tags']) : [],
      imageUrl: json['image_url'] as String?,
      availability: json['availability'] as bool? ?? true,
      addons: json['addons'] is List ? List<dynamic>.from(json['addons']) : [],
    );
  }
}