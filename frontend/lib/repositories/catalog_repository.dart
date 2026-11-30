import '../models/ai.dart';
import '../models/product.dart';
import '../services/api_service.dart';

/// Reads the backend's shared MOCK catalog and runs AI parsing/commands.
/// The app never keeps its own copy of the catalog.
class CatalogRepository {
  CatalogRepository(this._api);

  final ApiService _api;

  Future<List<Product>> storeCatalog(String storeId, {String? query, bool includeInactive = false}) async {
    final data = await _api.get('/api/catalog/$storeId', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      if (includeInactive) 'include_inactive': 'true',
    });
    return [for (final p in data as List) Product.fromJson(p as Map<String, dynamic>)];
  }

  Future<ParseResult> parseCustomerRequest(String text, List<String> storeIds) async => ParseResult.fromJson(
      await _api.post('/api/ai/customer/parse', {'text': text, 'store_ids': storeIds}) as Map<String, dynamic>);

  Future<List<ItemMatch>> matchItems(List<ExtractedItem> items, List<String> storeIds) async {
    final data = await _api.post('/api/ai/customer/match', {'items': [for (final i in items) i.toJson()], 'store_ids': storeIds});
    return [for (final m in data as List) ItemMatch.fromJson(m as Map<String, dynamic>)];
  }

  Future<Proposal> shopkeeperCommand(String storeId, String text, {String? contextProductId}) async =>
      Proposal.fromJson(await _api.post('/api/ai/shopkeeper/command', {
        'store_id': storeId,
        'text': text,
        'context_product_id': ?contextProductId,
      }) as Map<String, dynamic>);

  /// Manual change from the catalog screen; returns a proposal that still needs confirmation.
  Future<Proposal> structuredOperation(Map<String, dynamic> operation) async =>
      Proposal.fromJson(await _api.post('/api/shopkeeper/operations', operation) as Map<String, dynamic>);

  Future<OperationResult> confirmOperation(String operationId) async =>
      OperationResult.fromJson(await _api.post('/api/ai/operations/$operationId/confirm') as Map<String, dynamic>);

  Future<OperationResult> rejectOperation(String operationId) async =>
      OperationResult.fromJson(await _api.post('/api/ai/operations/$operationId/reject') as Map<String, dynamic>);
}
