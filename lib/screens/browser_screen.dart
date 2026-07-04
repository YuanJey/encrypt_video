import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../services/sniffer_service.dart';
import '../widgets/sniff_result_bottom_sheet.dart';

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  final GlobalKey webViewKey = GlobalKey();
  InAppWebViewController? webViewController;
  InAppWebViewSettings settings = InAppWebViewSettings(
    useShouldInterceptRequest: true,
    useOnLoadResource: true,
    mediaPlaybackRequiresUserGesture: true,
    allowsInlineMediaPlayback: true,
    javaScriptEnabled: true,
  );

  final TextEditingController _urlController = TextEditingController(text: "https://bing.com");
  double progress = 0;
  
  final SnifferService _snifferService = SnifferService();

  @override
  void initState() {
    super.initState();
  }

  void _onSniffFabClicked() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const SniffResultBottomSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios),
          onPressed: () async {
            if (await webViewController?.canGoBack() ?? false) {
              webViewController?.goBack();
            }
          },
        ),
        title: TextField(
          controller: _urlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: "Enter URL",
            border: InputBorder.none,
          ),
          onSubmitted: (value) {
            var url = WebUri(value);
            if (url.scheme.isEmpty) {
              url = WebUri("https://bing.com/search?q=$value");
            }
            webViewController?.loadUrl(urlRequest: URLRequest(url: url));
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.arrow_forward_ios),
            onPressed: () async {
              if (await webViewController?.canGoForward() ?? false) {
                webViewController?.goForward();
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              webViewController?.reload();
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          InAppWebView(
            key: webViewKey,
            initialUrlRequest: URLRequest(url: WebUri(_urlController.text)),
            initialSettings: settings,
            onWebViewCreated: (controller) {
              webViewController = controller;
              controller.addJavaScriptHandler(
                handlerName: 'videoSniffer',
                callback: (args) {
                  if (args.isNotEmpty) {
                    final url = args[0] as String;
                    _snifferService.addUrl(url);
                  }
                },
              );
            },
            onLoadStop: (controller, url) async {
              await controller.evaluateJavascript(source: """
                setInterval(function() {
                  function sniffVideos(doc) {
                    try {
                      var videos = doc.getElementsByTagName('video');
                      for (var i = 0; i < videos.length; i++) {
                        var src = videos[i].src;
                        if (src && src.startsWith('http')) {
                          window.flutter_inappwebview.callHandler('videoSniffer', src);
                        }
                        var sources = videos[i].getElementsByTagName('source');
                        for (var j = 0; j < sources.length; j++) {
                          var s_src = sources[j].src;
                          if (s_src && s_src.startsWith('http')) {
                            window.flutter_inappwebview.callHandler('videoSniffer', s_src);
                          }
                        }
                      }
                      var iframes = doc.getElementsByTagName('iframe');
                      for (var k = 0; k < iframes.length; k++) {
                        sniffVideos(iframes[k].contentDocument || iframes[k].contentWindow.document);
                      }
                    } catch (e) { /* Ignore cross-origin iframe errors */ }
                  }
                  sniffVideos(document);
                }, 1000);
              """);
            },
            onLoadStart: (controller, url) {
              _snifferService.clear(); // Clear sniffed URLs on new page
              setState(() {
                _urlController.text = url?.toString() ?? '';
              });
            },
            onLoadResource: (controller, resource) {
              final url = resource.url?.toString() ?? "";
              final initiatorType = resource.initiatorType ?? "";
              if (initiatorType.toLowerCase() == 'video' || url.contains('.m3u8') || url.contains('.mp4') || url.contains('.ts')) {
                if (url.startsWith('http')) {
                  _snifferService.addUrl(url);
                }
              }
            },
            onProgressChanged: (controller, p) {
              setState(() {
                progress = p / 100;
              });
            },
            shouldInterceptRequest: (controller, request) async {
              final url = request.url.toString();
              if (url.contains('.m3u8') || url.contains('.mp4') || url.contains('.flv')) {
                _snifferService.addUrl(url);
              }
              return null;
            },
          ),
          if (progress < 1.0)
            LinearProgressIndicator(value: progress),
        ],
      ),
      floatingActionButton: ValueListenableBuilder<List<String>>(
        valueListenable: _snifferService.sniffedUrls,
        builder: (context, urls, child) {
          if (urls.isEmpty) return const SizedBox.shrink();
          
          return Badge(
            label: Text('${urls.length}'),
            child: FloatingActionButton(
              onPressed: _onSniffFabClicked,
              backgroundColor: Colors.green,
              child: const Icon(Icons.download, color: Colors.white),
            ),
          );
        },
      ),
    );
  }
}
