import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class StorageService {

  static const _channel = MethodChannel('com.safetyknight/external_storage');

  /// Let user pick an original video file to encrypt without copying
  static Future<File?> pickVideoFile() async {
    try {
      final String? path = await _channel.invokeMethod('pickExternalFile');
      if (path != null && path.isNotEmpty) {
        return File(path);
      }
    } catch (e) {
      debugPrint("Native picker error: $e");
    }
    return null;
  }


  /// Let user pick an already encrypted (.enc) file to play using Native zero-copy tunnel
  static Future<File?> pickEncryptedFile() async {
    try {
      final String? path = await _channel.invokeMethod('pickExternalFile');
      if (path != null && path.isNotEmpty) {
        return File(path);
      }
    } catch (e) {
      debugPrint("Native picker error: $e");
    }
    return null;
  }

  /// Let user pick an external folder and create a new 0-byte file inside it
  static Future<String?> pickExternalFolderAndCreateFile(String fileName) async {
    try {
      final String? path = await _channel.invokeMethod('pickExternalFolderAndCreate', {'fileName': fileName});
      if (path != null && path.isNotEmpty) {
        return path;
      }
    } catch (e) {
      debugPrint("Native folder picker error: $e");
    }
    return null;
  }

  /// Release the security-scoped bookmark to prevent memory leaks
  static Future<void> releaseExternalFile(String path) async {
    try {
      await _channel.invokeMethod('releaseExternalFile', {'path': path});
    } catch (e) {
      debugPrint("Failed to release external file: $e");
    }
  }

}
