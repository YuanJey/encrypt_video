import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'crypto_service.dart';

class LocalVideoServer {
  final File file;
  HttpServer? _server;
  Uint8List? _decryptedHead;
  int _encryptLength = 0;

  int _filePhysicalLength = 0;
  int _plainTextVirtualLength = 0;

  LocalVideoServer(this.file);

  /// Starts the HTTP server and returns the local URL to stream the video.
  Future<String> start() async {
    _filePhysicalLength = await file.length();
    
    final randomAccessSource = await file.open(mode: FileMode.read);
    final headerBytes = await randomAccessSource.read(12);
    
    final magicHeader = ascii.encode('SAFT');
    
    if (headerBytes.length == 12 &&
        headerBytes[0] == magicHeader[0] &&
        headerBytes[1] == magicHeader[1] &&
        headerBytes[2] == magicHeader[2] &&
        headerBytes[3] == magicHeader[3]) {
        
        final view = ByteData.view(Uint8List.fromList(headerBytes).buffer);
        _encryptLength = view.getUint64(4, Endian.big);
        _plainTextVirtualLength = _filePhysicalLength - 12;
        
        // Read and decrypt the head into memory for ultra-fast streaming
        final encryptedHead = await randomAccessSource.read(_encryptLength);
        _decryptedHead = await CryptoService.decryptChunk(encryptedHead);
    } else {
        // Fallback for extremely old fully encrypted files.
        // We throw an exception here because streaming full files requires 
        // full CTR block mapping or full disk decryption which defeats the purpose.
        await randomAccessSource.close();
        throw Exception("此视频使用的是旧版全量加密，不支持秒播流媒体。请使用新版局部加密重新加密此视频。");
    }
    await randomAccessSource.close();

    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
    
    debugPrint("LocalVideoServer started on port ${_server!.port}");
    return 'http://127.0.0.1:${_server!.port}/video.mp4';
  }

  void _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.add('Accept-Ranges', 'bytes');
    response.headers.contentType = ContentType.parse('video/mp4');

    int start = 0;
    int end = _plainTextVirtualLength - 1;

    final rangeHeader = request.headers.value('range');
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final range = rangeHeader.substring(6).split('-');
      if (range.isNotEmpty && range[0].isNotEmpty) {
        start = int.parse(range[0]);
      }
      if (range.length > 1 && range[1].isNotEmpty) {
        end = int.parse(range[1]);
      }
      
      response.statusCode = HttpStatus.partialContent;
      response.headers.add('Content-Range', 'bytes $start-$end/$_plainTextVirtualLength');
    } else {
      response.statusCode = HttpStatus.ok;
    }
    
    final contentLength = end - start + 1;
    response.headers.contentLength = contentLength;
    
    if (request.method == 'HEAD') {
      await response.close();
      return;
    }

    try {
      int bytesSent = 0;
      int currentOffset = start;
      
      final raf = await file.open(mode: FileMode.read);
      
      while (bytesSent < contentLength) {
        int toSend = contentLength - bytesSent;
        
        if (currentOffset < _encryptLength) {
          // Serve from decrypted memory cache
          int availableInHead = _encryptLength - currentOffset;
          int chunkLen = toSend < availableInHead ? toSend : availableInHead;
          
          response.add(_decryptedHead!.sublist(currentOffset, currentOffset + chunkLen));
          bytesSent += chunkLen;
          currentOffset += chunkLen;
        } else {
          // Serve directly from physical file (skip the 12 byte header)
          await raf.setPosition(currentOffset + 12);
          
          // Read in chunks of 1MB
          int chunkSize = toSend < 1024 * 1024 ? toSend : 1024 * 1024;
          final chunk = await raf.read(chunkSize);
          if (chunk.isEmpty) break; // EOF
          
          response.add(chunk);
          bytesSent += chunk.length;
          currentOffset += chunk.length;
        }
      }
      
      await raf.close();
    } catch (e) {
      debugPrint("Streaming error: $e");
    } finally {
      await response.close();
    }
  }

  void stop() {
    _server?.close(force: true);
    debugPrint("LocalVideoServer stopped");
  }
}
