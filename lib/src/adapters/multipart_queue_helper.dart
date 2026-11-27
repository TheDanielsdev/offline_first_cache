import 'dart:io';
import 'package:dio/dio.dart';
import '../models/offline_file.dart';

/// Helper to serialize and reconstruct multipart / file upload requests for offline queuing.
class MultipartQueueHelper {
  static const String markerKey = '_is_multipart';
  static const String fieldsKey = '_fields';
  static const String filesKey = '_files';

  /// Converts fields and offline files into a queue-safe JSON body map.
  static Map<String, dynamic> createQueuedBody({
    Map<String, dynamic> fields = const {},
    List<OfflineFile> files = const [],
  }) {
    return {
      markerKey: true,
      fieldsKey: fields.map((k, v) => MapEntry(k, v?.toString() ?? '')),
      filesKey: files.map((f) => f.toJson()).toList(),
    };
  }

  /// Checks if a request body represents a queued multipart request.
  static bool isMultipartBody(Map<String, dynamic>? body) {
    return body != null && body[markerKey] == true;
  }

  /// Reconstructs a live [FormData] instance from the queued body.
  /// Throws [FileSystemException] if any referenced file has been deleted or moved from disk.
  static Future<FormData> rebuildFormData(Map<String, dynamic> body) async {
    final formData = FormData();

    final fields = body[fieldsKey];
    if (fields is Map) {
      for (final entry in fields.entries) {
        formData.fields.add(
          MapEntry(entry.key.toString(), entry.value?.toString() ?? ''),
        );
      }
    }

    final rawFiles = body[filesKey];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is Map) {
          final offlineFile =
              OfflineFile.fromJson(Map<String, dynamic>.from(item));
          if (!offlineFile.exists) {
            throw FileSystemException(
              'Offline queued file not found on disk',
              offlineFile.path,
            );
          }
          final multipartFile = await offlineFile.toMultipartFile();
          formData.files.add(MapEntry(offlineFile.key, multipartFile));
        }
      }
    }

    return formData;
  }
}
