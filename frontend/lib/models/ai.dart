import '../core/utils/formatters.dart';
import 'product.dart';

class ExtractedItem {
  const ExtractedItem({required this.name, this.quantity, this.unit, this.brand});

  final String name;
  final num? quantity;
  final String? unit;
  final String? brand;

  ExtractedItem copyWith({String? name, num? quantity, String? unit}) =>
      ExtractedItem(name: name ?? this.name, quantity: quantity ?? this.quantity, unit: unit ?? this.unit, brand: brand);

  factory ExtractedItem.fromJson(Map<String, dynamic> j) => ExtractedItem(
        name: j['name'] as String,
        quantity: parseNum(j['quantity']),
        unit: j['unit'] as String?,
        brand: j['brand'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (quantity != null) 'quantity': quantity,
        if (unit != null) 'unit': unit,
        if (brand != null) 'brand': brand,
      };
}

class MatchCandidate {
  const MatchCandidate({required this.product, required this.storeName, required this.score, this.quantityInProductUnit, this.warnings = const []});

  final Product product;
  final String storeName;
  final double score;
  final num? quantityInProductUnit;
  final List<String> warnings;

  factory MatchCandidate.fromJson(Map<String, dynamic> j) => MatchCandidate(
        product: Product.fromJson(j['product'] as Map<String, dynamic>),
        storeName: j['store_name'] as String,
        score: (j['score'] as num).toDouble(),
        quantityInProductUnit: parseNum(j['quantity_in_product_unit']),
        warnings: [for (final w in (j['warnings'] as List? ?? [])) w as String],
      );
}

class ItemMatch {
  const ItemMatch({required this.item, required this.status, this.candidates = const [], this.message = ''});

  final ExtractedItem item;
  final String status; // matched | ambiguous | not_found | needs_input
  final List<MatchCandidate> candidates;
  final String message;

  factory ItemMatch.fromJson(Map<String, dynamic> j) => ItemMatch(
        item: ExtractedItem.fromJson(j['item'] as Map<String, dynamic>),
        status: j['status'] as String,
        candidates: [for (final c in (j['candidates'] as List? ?? [])) MatchCandidate.fromJson(c as Map<String, dynamic>)],
        message: (j['message'] as String?) ?? '',
      );
}

class ParseResult {
  const ParseResult({required this.items, required this.matches, required this.source, this.message = ''});

  final List<ExtractedItem> items;
  final List<ItemMatch> matches;
  final String source; // primary | fallback | deterministic
  final String message;

  factory ParseResult.fromJson(Map<String, dynamic> j) {
    final extraction = j['extraction'] as Map<String, dynamic>;
    return ParseResult(
      items: [for (final i in (extraction['items'] as List)) ExtractedItem.fromJson(i as Map<String, dynamic>)],
      matches: [for (final m in (j['matches'] as List? ?? [])) ItemMatch.fromJson(m as Map<String, dynamic>)],
      source: j['source'] as String,
      message: (j['message'] as String?) ?? '',
    );
  }
}

class Proposal {
  const Proposal({
    required this.status,
    required this.summary,
    this.operationId,
    this.operationType,
    this.product,
    this.currentValue,
    this.proposedValue,
    this.candidates = const [],
    this.expiresAt,
  });

  final String? operationId;
  final String? operationType;
  final String status; // PENDING | NEEDS_CLARIFICATION | SEARCH_RESULTS
  final String summary;
  final Product? product;
  final String? currentValue;
  final String? proposedValue;
  final List<Product> candidates;
  final DateTime? expiresAt;

  bool get needsConfirmation => status == 'PENDING' && operationId != null;

  factory Proposal.fromJson(Map<String, dynamic> j) => Proposal(
        operationId: j['operation_id'] as String?,
        operationType: j['operation_type'] as String?,
        status: j['status'] as String,
        summary: j['summary'] as String,
        product: j['product'] == null ? null : Product.fromJson(j['product'] as Map<String, dynamic>),
        currentValue: j['current_value'] as String?,
        proposedValue: j['proposed_value'] as String?,
        candidates: [for (final c in (j['candidates'] as List? ?? [])) Product.fromJson(c as Map<String, dynamic>)],
        expiresAt: j['expires_at'] == null ? null : DateTime.parse(j['expires_at'] as String),
      );
}

class OperationResult {
  const OperationResult({required this.status, required this.message});

  final String status; // EXECUTED | REJECTED | FAILED
  final String message;

  factory OperationResult.fromJson(Map<String, dynamic> j) =>
      OperationResult(status: j['status'] as String, message: j['message'] as String);
}
