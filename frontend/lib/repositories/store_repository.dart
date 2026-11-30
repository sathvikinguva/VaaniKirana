import '../models/store.dart';
import '../services/api_service.dart';

class StoreRepository {
  StoreRepository(this._api);

  final ApiService _api;

  Future<List<Store>> listStores() async =>
      [for (final s in await _api.get('/api/stores') as List) Store.fromJson(s as Map<String, dynamic>)];

  Future<List<Membership>> myMemberships() async =>
      [for (final m in await _api.get('/api/shopkeeper/membership') as List) Membership.fromJson(m as Map<String, dynamic>)];

  Future<Membership> requestMembership(String storeId) async =>
      Membership.fromJson(await _api.post('/api/stores/$storeId/membership-request') as Map<String, dynamic>);

  Future<List<Membership>> pendingMemberships() async =>
      [for (final m in await _api.get('/api/admin/memberships/pending') as List) Membership.fromJson(m as Map<String, dynamic>)];

  Future<Membership> reviewMembership(String membershipId, {required bool approve}) async => Membership.fromJson(
      await _api.post('/api/admin/memberships/$membershipId/review', {'approve': approve}) as Map<String, dynamic>);
}
