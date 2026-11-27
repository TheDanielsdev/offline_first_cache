import 'dart:math';

/// Representation of HTTP `Cache-Control` directives parsed from response headers.
class CacheControl {
  /// The `max-age` directive in seconds.
  final int? maxAgeSeconds;

  /// The `stale-while-revalidate` directive in seconds.
  final int? staleWhileRevalidateSeconds;

  /// `no-cache`: Resource must be revalidated before use.
  final bool noCache;

  /// `no-store`: Resource must never be cached.
  final bool noStore;

  /// `must-revalidate`: Stale cache must not be used without server validation.
  final bool mustRevalidate;

  /// `private`: Intended for a single user.
  final bool isPrivate;

  /// `public`: May be stored by any cache.
  final bool isPublic;

  const CacheControl({
    this.maxAgeSeconds,
    this.staleWhileRevalidateSeconds,
    this.noCache = false,
    this.noStore = false,
    this.mustRevalidate = false,
    this.isPrivate = false,
    this.isPublic = false,
  });

  /// Parse a `Cache-Control` header string.
  /// Returns `null` if the header is empty or missing.
  static CacheControl? parse(String? headerValue) {
    if (headerValue == null || headerValue.trim().isEmpty) return null;

    int? maxAge;
    int? staleWhileRevalidate;
    bool noCache = false;
    bool noStore = false;
    bool mustRevalidate = false;
    bool isPrivate = false;
    bool isPublic = false;

    // Directives can be comma-separated, e.g. "public, max-age=3600, stale-while-revalidate=60"
    final parts = headerValue.split(',');
    for (final part in parts) {
      final directive = part.trim().toLowerCase();
      if (directive.isEmpty) continue;

      if (directive == 'no-cache') {
        noCache = true;
      } else if (directive == 'no-store') {
        noStore = true;
      } else if (directive == 'must-revalidate') {
        mustRevalidate = true;
      } else if (directive == 'private') {
        isPrivate = true;
      } else if (directive == 'public') {
        isPublic = true;
      } else if (directive.startsWith('max-age=')) {
        final rawVal = directive.substring('max-age='.length).trim();
        final val = int.tryParse(rawVal);
        if (val != null && val >= 0) {
          maxAge = val;
        }
      } else if (directive.startsWith('s-maxage=')) {
        final rawVal = directive.substring('s-maxage='.length).trim();
        final val = int.tryParse(rawVal);
        if (val != null && val >= 0) {
          maxAge = val;
        }
      } else if (directive.startsWith('stale-while-revalidate=')) {
        final rawVal =
            directive.substring('stale-while-revalidate='.length).trim();
        final val = int.tryParse(rawVal);
        if (val != null && val >= 0) {
          staleWhileRevalidate = val;
        }
      }
    }

    return CacheControl(
      maxAgeSeconds: maxAge,
      staleWhileRevalidateSeconds: staleWhileRevalidate,
      noCache: noCache,
      noStore: noStore,
      mustRevalidate: mustRevalidate,
      isPrivate: isPrivate,
      isPublic: isPublic,
    );
  }

  /// Calculates effective TTL in seconds given optional `Age` header value.
  int? computeTtlSeconds({String? ageHeader}) {
    if (maxAgeSeconds == null) return null;
    int age = 0;
    if (ageHeader != null) {
      age = int.tryParse(ageHeader.trim()) ?? 0;
    }
    return max(0, maxAgeSeconds! - age);
  }
}
