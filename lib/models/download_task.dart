import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

enum TaskState {
  pending,
  parsing,
  downloading,
  merging,
  encrypting,
  completed,
  error,
}

class DownloadTask extends ChangeNotifier {
  final String id;
  final String url;
  final String fileName;
  
  TaskState _state = TaskState.pending;
  double _progress = 0.0;
  String _statusMessage = 'Pending...';
  String? _errorMessage;
  bool _isLive = false;
  bool _stopRequested = false;
  int _downloadedBytes = 0;
  HeadlessInAppWebView? _headlessWebView;

  DownloadTask({
    required this.id,
    required this.url,
    required this.fileName,
  });

  TaskState get state => _state;
  double get progress => _progress;
  String get statusMessage => _statusMessage;
  String? get errorMessage => _errorMessage;
  bool get isLive => _isLive;
  bool get stopRequested => _stopRequested;
  int get downloadedBytes => _downloadedBytes;

  HeadlessInAppWebView? get headlessWebView => _headlessWebView;

  void setHeadlessWebView(HeadlessInAppWebView? webView) {
    _headlessWebView = webView;
  }

  void setIsLive(bool value) {
    _isLive = value;
    notifyListeners();
  }
  
  void setDownloadedBytes(int bytes) {
    _downloadedBytes = bytes;
    notifyListeners();
  }

  void updateState(TaskState newState, {String? message}) {
    _state = newState;
    if (message != null) _statusMessage = message;
    notifyListeners();
  }

  void updateProgress(double newProgress) {
    _progress = newProgress;
    notifyListeners();
  }

  void stopRecording() {
    if (_isLive && _state == TaskState.downloading) {
      _stopRequested = true;
      updateState(TaskState.merging, message: "Stopping recording and packing...");
      if (_headlessWebView != null) {
        _headlessWebView!.dispose();
        _headlessWebView = null;
      }
    }
  }

  void setError(String error) {
    _state = TaskState.error;
    _errorMessage = error;
    _statusMessage = 'Error';
    notifyListeners();
  }
}
