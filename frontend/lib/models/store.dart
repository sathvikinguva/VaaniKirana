enum UserRole { customer, shopkeeper, admin }

class Profile {
  const Profile({required this.id, required this.role, this.fullName = '', this.email});

  final String id;
  final UserRole role;
  final String fullName;
  final String? email;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'] as String,
        role: UserRole.values.byName(j['role'] as String),
        fullName: (j['full_name'] as String?) ?? '',
        email: j['email'] as String?,
      );
}

class Store {
  const Store({required this.id, required this.name, this.description = '', this.address = '', this.city = ''});

  final String id;
  final String name;
  final String description;
  final String address;
  final String city;

  factory Store.fromJson(Map<String, dynamic> j) => Store(
        id: j['id'] as String,
        name: j['name'] as String,
        description: (j['description'] as String?) ?? '',
        address: (j['address'] as String?) ?? '',
        city: (j['city'] as String?) ?? '',
      );
}

enum MembershipStatus { PENDING, APPROVED, REJECTED } // ignore: constant_identifier_names

class Membership {
  const Membership({required this.id, required this.storeId, required this.status, this.store, this.userId = ''});

  final String id;
  final String storeId;
  final String userId;
  final MembershipStatus status;
  final Store? store;

  factory Membership.fromJson(Map<String, dynamic> j) => Membership(
        id: j['id'] as String,
        storeId: j['store_id'] as String,
        userId: (j['user_id'] as String?) ?? '',
        status: MembershipStatus.values.byName(j['status'] as String),
        store: j['store'] == null ? null : Store.fromJson(j['store'] as Map<String, dynamic>),
      );
}
