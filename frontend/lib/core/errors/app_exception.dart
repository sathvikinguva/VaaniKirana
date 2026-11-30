/// Error surfaced to the UI. Messages are already user-friendly.
class AppException implements Exception {
  const AppException(this.message, {this.code = 'error', this.statusCode});

  final String message;
  final String code;
  final int? statusCode;

  bool get isStaleReview => code == 'review_stale';
  bool get isUnauthenticated => statusCode == 401;

  @override
  String toString() => message;
}

String errorMessage(Object error) {
  if (error is AppException) return error.message;
  return 'Something went wrong. Please try again.';
}
