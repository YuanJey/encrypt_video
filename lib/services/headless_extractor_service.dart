import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'download_service.dart';

class HeadlessExtractorService {
  static final HeadlessExtractorService _instance = HeadlessExtractorService._internal();
  factory HeadlessExtractorService() => _instance;
  HeadlessExtractorService._internal();

  Future<void> startExtraction(String url) async {
    HeadlessInAppWebView? headlessWebView;
    
    headlessWebView = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        mediaPlaybackRequiresUserGesture: false,
        javaScriptEnabled: true,
        useShouldInterceptRequest: true,
      ),
      onWebViewCreated: (controller) {
        debugPrint("HeadlessWebView created for: $url");
      },
      onLoadStart: (controller, url) {
        debugPrint("HeadlessWebView started loading: $url");
      },
      onLoadStop: (controller, url) async {
        debugPrint("HeadlessWebView stopped loading: $url");
        // Try to trigger video playback to force stream initialization
        await controller.evaluateJavascript(source: '''
          setTimeout(function() {
            var videos = document.getElementsByTagName('video');
            for(var i = 0; i < videos.length; i++) {
              videos[i].muted = true;
              var playPromise = videos[i].play();
              if (playPromise !== undefined) {
                playPromise.catch(function(error) {});
              }
            }
          }, 3000);
        ''');
      },
      shouldInterceptRequest: (controller, request) async {
        final reqUrl = request.url.toString();
        if (reqUrl.contains('.m3u8')) {
          debugPrint("HeadlessWebView intercepted M3U8: $reqUrl");
          
          // M3U8 found! We pass it to the DownloadService.
          // The DownloadTask needs to hold the headlessWebView reference to keep it alive.
          
          // First, we need to get cookies to pass to Dio if needed
          final cookies = await CookieManager.instance().getCookies(url: WebUri(url));
          String cookieString = cookies.map((e) => '${e.name}=${e.value}').join('; ');
          
          // We must ensure DownloadService handles it
          // Wait, DownloadService().startDownloadAndEncrypt doesn't accept headers yet.
          // But as discussed, Dio might not even need cookies if the HeadlessWebView keeps the WebSocket alive!
          // We just start the download and attach the webview to the task.
          
          // Prevent multiple downloads from the same headless instance
          if (headlessWebView != null) {
             final hwv = headlessWebView;
             headlessWebView = null; // Detach locally so we don't fire multiple times
             
             // Run async
             Future.microtask(() async {
                final task = await DownloadService().startDownloadAndEncrypt(null, reqUrl, titlePrefix: "Auto-Sniffed: ");
                if (task != null) {
                  task.setHeadlessWebView(hwv);
                } else {
                  hwv?.dispose(); // if user cancelled storage picker, destroy webview
                }
             });
          }
        }
        return null;
      },
    );

    await headlessWebView?.run();
  }
}
