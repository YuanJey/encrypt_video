import 'package:flutter/foundation.dart';

class SnifferService {
  static final SnifferService _instance = SnifferService._internal();

  factory SnifferService() {
    return _instance;
  }

  SnifferService._internal();

  final ValueNotifier<List<String>> sniffedUrls = ValueNotifier([]);

  void addUrl(String url) {
    if (url.isEmpty) return;
    final cleanUrl = url.split('?').first; // Basic cleanup to avoid duplicates with different query params
    
    // Check if we already have it to avoid spamming
    bool exists = sniffedUrls.value.any((e) => e.split('?').first == cleanUrl);
    if (!exists) {
      final updatedList = List<String>.from(sniffedUrls.value)..add(url);
      sniffedUrls.value = updatedList;
    }
  }

  void clear() {
    sniffedUrls.value = [];
  }
}
