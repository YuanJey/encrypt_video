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

  String? _customPlaylist;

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
        
        // -----------------------------------------------------------------
        // NEW: Check for SAFT_IDX footer to rebuild perfect M3U8 chunk map
        // -----------------------------------------------------------------
        Uint8List? footerBytes;
        if (_plainTextVirtualLength <= _encryptLength) {
          if (_decryptedHead != null && _decryptedHead!.length >= 12) {
            footerBytes = _decryptedHead!.sublist(_decryptedHead!.length - 12);
          }
        } else {
          await randomAccessSource.setPosition(_filePhysicalLength - 12);
          footerBytes = await randomAccessSource.read(12);
        }
        
        if (footerBytes != null && footerBytes.length == 12) {
          final magic = ascii.decode(footerBytes.sublist(0, 8), allowInvalid: true);
          if (magic == 'SAFT_IDX') {
            final jsonLen = ByteData.view(footerBytes.buffer, footerBytes.offsetInBytes, 12).getUint32(8, Endian.big);
            
            Uint8List jsonBytes;
            if (_plainTextVirtualLength <= _encryptLength) {
              jsonBytes = _decryptedHead!.sublist(_decryptedHead!.length - 12 - jsonLen, _decryptedHead!.length - 12);
            } else {
              await randomAccessSource.setPosition(_filePhysicalLength - 12 - jsonLen);
              jsonBytes = await randomAccessSource.read(jsonLen);
            }
            
            final jsonStr = utf8.decode(jsonBytes);
            final decoded = jsonDecode(jsonStr);
            
            List<dynamic> chunkMap;
            int? initLen;
            if (decoded is List) {
              chunkMap = decoded;
            } else if (decoded is Map) {
              chunkMap = decoded['chunks'] as List;
              initLen = decoded['initLen'] as int?;
            } else {
              chunkMap = [];
            }
            
            StringBuffer sb = StringBuffer();
            sb.writeln('#EXTM3U');
            sb.writeln('#EXT-X-VERSION:4');
            sb.writeln('#EXT-X-PLAYLIST-TYPE:VOD');
            
            double maxDur = 0;
            for (var c in chunkMap) {
              double d = (c['dur'] as num).toDouble();
              if (d > maxDur) maxDur = d;
            }
            sb.writeln('#EXT-X-TARGETDURATION:${maxDur.ceil()}');
            sb.writeln('#EXT-X-MEDIA-SEQUENCE:0');
            
            if (initLen != null) {
              sb.writeln('#EXT-X-MAP:URI="video.ts",BYTERANGE="$initLen@0"');
            }
            
            int currentOffset = initLen ?? 0;
            for (var chunk in chunkMap) {
              final dur = chunk['dur'];
              final len = chunk['len'];
              sb.writeln('#EXTINF:$dur,');
              sb.writeln('#EXT-X-BYTERANGE:$len@$currentOffset');
              sb.writeln('video.ts');
              currentOffset += len as int;
            }
            sb.writeln('#EXT-X-ENDLIST');
            
            _customPlaylist = sb.toString();
            _plainTextVirtualLength -= (12 + jsonLen);
            
            if (_plainTextVirtualLength <= _encryptLength) {
              _decryptedHead = _decryptedHead!.sublist(0, _plainTextVirtualLength);
              _encryptLength = _plainTextVirtualLength;
            }
          }
        }
        // -----------------------------------------------------------------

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
    
    // Extract original extension
    String ext = '.mp4';
    if (file.path.endsWith('.ts.enc')) {
      ext = '.ts';
    } else if (file.path.endsWith('.mp4.enc')) {
      ext = '.mp4';
    } else if (file.path.endsWith('.mov.enc')) {
      ext = '.mov';
    } else {
      // Magic byte auto-detection (rescue older files)
      if (_decryptedHead != null && _decryptedHead!.isNotEmpty && _decryptedHead![0] == 0x47) {
        ext = '.ts';
      }
    }
    
    debugPrint("LocalVideoServer started on port ${_server!.port}");
    if (ext == '.ts') {
      // AVPlayer requires a playlist to play TS files robustly
      return 'http://127.0.0.1:${_server!.port}/playlist.m3u8';
    }
    return 'http://127.0.0.1:${_server!.port}/video$ext';
  }

  void _handleRequest(HttpRequest request) async {
    final response = request.response;
    
    if (request.uri.path.endsWith('.m3u8')) {
      response.headers.contentType = ContentType.parse('application/vnd.apple.mpegurl');
      final playlist = _customPlaylist ?? '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:100000
#EXT-X-MEDIA-SEQUENCE:0
#EXTINF:100000.0,
video.ts
#EXT-X-ENDLIST''';
      response.write(playlist);
      await response.close();
      return;
    }

    response.headers.add('Accept-Ranges', 'bytes');
    
    if (request.uri.path.endsWith('.ts')) {
      response.headers.contentType = ContentType.parse('video/mp2t');
    } else if (request.uri.path.endsWith('.mov')) {
      response.headers.contentType = ContentType.parse('video/quicktime');
    } else {
      response.headers.contentType = ContentType.parse('video/mp4');
    }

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
