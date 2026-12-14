/// A custom context-specific exception for TAR archive reading and extraction errors.
///
/// Implements the Exception handling specification of the project by wrapping
/// all underlying platform or parser exceptions.
class TarException implements Exception {
  /// The descriptive error message.
  final String message;

  /// The underlying cause exception, if any.
  final Object? cause;

  /// Creates a new [TarException] with the given [message] and optional [cause].
  const TarException(this.message, [this.cause]);

  @override
  String toString() {
    if (cause != null) {
      return 'TarException: $message (Caused by: $cause)';
    }
    return 'TarException: $message';
  }
}

