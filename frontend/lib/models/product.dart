import '../core/utils/formatters.dart';

const kUnits = ['kg', 'g', 'litre', 'ml', 'packet', 'piece', 'dozen'];

/// A product from the backend's shared MOCK catalog.
class Product {
  const Product({
    required this.id,
    required this.storeId,
    required this.name,
    required this.unit,
    required this.category,
    this.brand,
    this.price,
    this.priceUncertain = false,
    this.stock,
    this.isActive = true,
    this.availability = 'in_stock',
  });

  final String id;
  final String storeId;
  final String name;
  final String? brand;
  final String category;
  final String unit;
  final num? price;
  final bool priceUncertain;
  final num? stock;
  final bool isActive;
  final String availability; // in_stock | out_of_stock | uncertain | inactive

  bool get hasReliablePrice => price != null && !priceUncertain;
  String get displayName => brand == null || name.toLowerCase().contains(brand!.toLowerCase()) ? name : '$brand $name';

  factory Product.fromJson(Map<String, dynamic> j) => Product(
        id: j['id'] as String,
        storeId: j['store_id'] as String,
        name: j['name'] as String,
        brand: j['brand'] as String?,
        category: (j['category'] as String?) ?? 'General',
        unit: j['unit'] as String,
        price: parseNum(j['price']),
        priceUncertain: (j['price_uncertain'] as bool?) ?? false,
        stock: parseNum(j['stock']),
        isActive: (j['is_active'] as bool?) ?? true,
        availability: (j['availability'] as String?) ?? 'in_stock',
      );
}
