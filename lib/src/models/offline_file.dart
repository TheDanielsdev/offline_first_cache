import 'dart:io';
import 'package:dio/dio.dart';

/// Represents a local file descriptor for offline multipart requests.
///
/// Stores file path and metadata without loading the entire binary file into
/// memory or database, allowing large media/documents to be safely queued offline.
class OfflineFile {
  /// The form field key name (e.g. 'avatar', 'document', 'photo').
  final String key;

  /// The absolute or relative filesystem path to the file.
  final String path;

  /// Optional display/attachment filename sent to the server.
  /// Defaults to the base name of [path].
  final String? filename;

  /// Optional MIME type string (e.g. 'image/jpeg', 'application/pdf').
  final String? contentType;

  const OfflineFile({
    required this.key,
    required this.path,
    this.filename,
    this.contentType,
  });

  /// Check whether the file currently exists on disk.
  bool get exists => File(path).existsSync();

  /// Converts this descriptor into a JSON-encodable map for persistent queue storage.
  Map<String, dynamic> toJson() => {
        'key': key,
        'path': path,
        if (filename != null) 'filename': filename,
        if (contentType != null) 'contentType': contentType,
      };

  /// Constructs an [OfflineFile] from a serialized map.
  factory OfflineFile.fromJson(Map<String, dynamic> json) => OfflineFile(
        key: json['key'] as String? ?? 'file',
        path: json['path'] as String,
        filename: json['filename'] as String?,
        contentType: json['contentType'] as String?,
      );

  /// Converts this descriptor to a Dio [MultipartFile] for transmission.
  Future<MultipartFile> toMultipartFile() {
    return MultipartFile.fromFile(
      path,
      filename: filename,
      contentType:
          contentType != null ? DioMediaType.parse(contentType!) : null,
    );
  }
}
