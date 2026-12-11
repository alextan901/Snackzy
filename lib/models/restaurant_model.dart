class RestaurantModel {
  final String restaurantId;
  final String ownerId;
  final String restaurantName;
  final String address;
  final String phone;
  final double latitude;
  final double longitude;
  final String cuisineType;
  final String? ssmNumber;
  final String? businessLicenseUrl;
  final bool isHalal;
  final double rating;
  final bool isOpen;
  final String? imageUrl;

  RestaurantModel({
    required this.restaurantId,
    required this.ownerId,
    required this.restaurantName,
    required this.address,
    required this.phone,
    required this.latitude,
    required this.longitude,
    this.cuisineType = 'Malaysian',
    this.ssmNumber,
    this.businessLicenseUrl,
    this.isHalal = true,
    this.rating = 5.0,
    this.isOpen = true,
    this.imageUrl,
  });

  factory RestaurantModel.fromJson(Map<String, dynamic> json) {
    return RestaurantModel(
      restaurantId: json['restaurant_id'] as String,
      ownerId: json['owner_id'] as String,
      restaurantName: json['restaurant_name'] as String,
      address: json['address'] as String,
      phone: json['phone'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      cuisineType: json['cuisine_type'] as String? ?? 'Malaysian',
      ssmNumber: json['ssm_number'] as String?,
      businessLicenseUrl: json['business_license_url'] as String?,
      isHalal: json['is_halal'] as bool? ?? true,
      rating: (json['rating'] as num?)?.toDouble() ?? 5.0,
      isOpen: json['is_open'] as bool? ?? true,
      imageUrl: json['image_url'] as String?,
    );
  }
}