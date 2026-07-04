import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/download_task.dart';
import '../services/sniffer_service.dart';

class M3U8Downloader {
  final Dio _dio = Dio();

  Future<File> downloadAndMerge(DownloadTask task) async {
    await WakelockPlus.enable();
    try {
      final tempDir = await getTemporaryDirectory();
      final taskDir = Directory(p.join(tempDir.path, task.id));
      if (!await taskDir.exists()) {
        await taskDir.create(recursive: true);
      }

      task.updateState(TaskState.parsing, message: "Fetching playlist...");
      var currentUrl = task.url;
      var playlistResponse = await _dio.get(currentUrl);
      var playlistContent = playlistResponse.data.toString();
      var lines = playlistContent.split('\n');

      // 1.5 Handle Master Playlist (Variant Playlist)
      bool isMaster = lines.any((l) => l.startsWith('#EXT-X-STREAM-INF'));
      if (isMaster) {
        task.updateState(TaskState.parsing, message: "Resolving Master Playlist...");
        for (int i = 0; i < lines.length; i++) {
          if (lines[i].startsWith('#EXT-X-STREAM-INF')) {
            for (int j = i + 1; j < lines.length; j++) {
              if (lines[j].trim().isNotEmpty && !lines[j].startsWith('#')) {
                String subUrl = lines[j].trim();
                currentUrl = Uri.parse(currentUrl).resolve(subUrl).toString();
                playlistResponse = await _dio.get(currentUrl);
                playlistContent = playlistResponse.data.toString();
                lines = playlistContent.split('\n');
                break;
              }
            }
            break;
          }
        }
      }

      bool isLive = !playlistContent.contains('#EXT-X-ENDLIST');
      task.setIsLive(isLive);

      if (isLive) {
        return await _downloadLive(task, taskDir, currentUrl);
      } else {
        return await _downloadVod(task, taskDir, currentUrl, playlistContent);
      }
    } catch (e) {
      task.setError(e.toString());
      rethrow;
    } finally {
      await WakelockPlus.disable();
    }
  }

  Future<File> _downloadLive(DownloadTask task, Directory taskDir, String playlistUrl) async {
    task.updateState(TaskState.downloading, message: "Recording Live Stream...");
    
    final mergedFile = File(p.join(taskDir.path, 'merged_video.ts'));
    if (await mergedFile.exists()) await mergedFile.delete();
    final sink = mergedFile.openSync(mode: FileMode.writeOnlyAppend);
    
    List<Map<String, dynamic>> chunkMap = [];
    Set<String> downloadedSegments = {};
    int totalDownloadedBytes = 0;
    
    int errors = 0;
    double targetDuration = 5.0;
    
    int? initLen;
    bool initSegmentDownloaded = false;
    
    while (!task.stopRequested) {
      try {
        // Dynamic Playlist Rotation Tracker
        final currentUri = Uri.parse(playlistUrl);
        if (currentUri.pathSegments.isNotEmpty) {
           final dirPath = currentUri.pathSegments.sublist(0, currentUri.pathSegments.length - 1).join('/');
           final sniffed = SnifferService().sniffedUrls.value;
           for (var url in sniffed.reversed) {
              try {
                final sUri = Uri.parse(url);
                if (sUri.pathSegments.isNotEmpty) {
                   final sDirPath = sUri.pathSegments.sublist(0, sUri.pathSegments.length - 1).join('/');
                   if (sDirPath == dirPath && sUri.pathSegments.last.endsWith('.m3u8')) {
                       playlistUrl = url;
                       break;
                   }
                }
              } catch (_) {}
           }
        }

        Response playlistRes;
        try {
          playlistRes = await _dio.get(playlistUrl);
        } on DioException catch (e) {
          if (e.response?.statusCode == 404 || e.response?.statusCode == 403) {
            errors++;
            if (errors > 3) {
              debugPrint("Playlist 404/403 for 3 consecutive polls. Stream ended gracefully.");
              break; // Break gracefully to trigger packing
            }
            await Future.delayed(const Duration(seconds: 2));
            continue;
          }
          rethrow;
        }

        final content = playlistRes.data.toString();
        final lines = content.split('\n');
        
        bool isEncrypted = false;
        String? keyUrl;
        String? ivString;
        int mediaSequence = 0;
        
        final tsUrls = <String>[];
        final segmentDurations = <double>[];

        for (var line in lines) {
          line = line.trim();
          if (line.startsWith('#EXT-X-TARGETDURATION:')) {
             targetDuration = double.tryParse(line.split(':')[1]) ?? 5.0;
          } else if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
            mediaSequence = int.tryParse(line.split(':')[1]) ?? 0;
          } else if (line.startsWith('#EXT-X-KEY:')) {
            if (line.contains('METHOD=AES-128')) {
              isEncrypted = true;
              final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
              if (uriMatch != null) keyUrl = uriMatch.group(1);
              final ivMatch = RegExp(r'IV=0x([0-9a-fA-F]+)').firstMatch(line);
              if (ivMatch != null) ivString = ivMatch.group(1);
            }
          } else if (line.startsWith('#EXT-X-MAP:')) {
            final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
            if (uriMatch != null && !initSegmentDownloaded) {
              // CMAF Init Segment found! We must download it immediately before any chunks.
              String initUrl = uriMatch.group(1)!;
              initUrl = Uri.parse(playlistUrl).resolve(initUrl).toString();
              
              try {
                final initRes = await _dio.get<List<int>>(initUrl, options: Options(responseType: ResponseType.bytes));
                final initBytes = initRes.data!;
                sink.writeFromSync(initBytes);
                initLen = initBytes.length;
                initSegmentDownloaded = true;
                totalDownloadedBytes += initBytes.length;
                task.setDownloadedBytes(totalDownloadedBytes);
                debugPrint("==== [M3U8] Downloaded CMAF Init Segment: $initLen bytes ====");
              } catch (e) {
                debugPrint("Failed to download init segment: $e");
              }
            }
          } else if (line.isEmpty || line.startsWith('#')) {
            if (line.startsWith('#EXTINF:')) {
              final val = line.substring(8).split(',')[0];
              segmentDurations.add(double.tryParse(val) ?? targetDuration);
            }
            continue;
          }
          
          if (line.startsWith('http')) {
            tsUrls.add(line);
          } else {
            tsUrls.add(Uri.parse(playlistUrl).resolve(line).toString());
          }
        }
        
        List<int>? aesKeyBytes;
        if (isEncrypted && keyUrl != null) {
          keyUrl = Uri.parse(playlistUrl).resolve(keyUrl).toString();
          try {
            final keyRes = await _dio.get<List<int>>(keyUrl, options: Options(responseType: ResponseType.bytes));
            aesKeyBytes = keyRes.data;
          } on DioException catch (e) {
             if (e.response?.statusCode == 404 || e.response?.statusCode == 403) {
                // Key rotated or missing, gracefully abort
                debugPrint("Key 404/403. Stream ended gracefully.");
                break;
             }
             rethrow;
          }
        }

        bool newSegmentsAdded = false;
        for (int i = 0; i < tsUrls.length; i++) {
          if (task.stopRequested) break;
          
          final url = tsUrls[i];
          if (downloadedSegments.contains(url)) continue; // De-duplication
          
          newSegmentsAdded = true;
          final seqNum = mediaSequence + i;
          final dur = i < segmentDurations.length ? segmentDurations[i] : targetDuration;
          
          List<int> chunkBytes;
          try {
            final chunkRes = await _dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
            chunkBytes = chunkRes.data!;
          } on DioException catch (e) {
             if (e.response?.statusCode == 404 || e.response?.statusCode == 403) {
                 downloadedSegments.add(url);
                 continue; // Skip missing chunks
             }
             rethrow;
          }
          
          if (isEncrypted && aesKeyBytes != null) {
            Uint8List currentIv;
            if (ivString != null) {
              String hex = ivString!.padLeft(32, '0');
              currentIv = Uint8List.fromList(List.generate(16, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16)));
            } else {
              final ByteData bd = ByteData(16);
              bd.setUint64(8, seqNum);
              currentIv = bd.buffer.asUint8List();
            }
            final key = enc.Key(Uint8List.fromList(aesKeyBytes));
            final iv = enc.IV(currentIv);
            final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: 'PKCS7'));
            try {
               chunkBytes = encrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(chunkBytes)), iv: iv);
            } catch (_) {
               final noPadEncrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: null));
               chunkBytes = noPadEncrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(chunkBytes)), iv: iv);
            }
          }
          
          sink.writeFromSync(chunkBytes);
          chunkMap.add({
            'dur': dur,
            'len': chunkBytes.length,
          });
          downloadedSegments.add(url);
          totalDownloadedBytes += chunkBytes.length;
          task.setDownloadedBytes(totalDownloadedBytes);
        }
        
        errors = 0;
        if (!task.stopRequested) {
           int delayMs = newSegmentsAdded ? (targetDuration * 1000).toInt() : 1000;
           await Future.delayed(Duration(milliseconds: delayMs));
        }

      } catch (e) {
        errors++;
        if (errors > 5) {
          debugPrint("Live stream disconnected after 5 retries. Error: $e");
          break; // Gracefully break out of loop instead of throwing exception
        }
        await Future.delayed(const Duration(seconds: 2));
      }
    }
    
    // Write JSON Footer to maintain exact M3U8 chunk structure for the LocalVideoServer
    task.updateState(TaskState.merging, message: "Packing live recording...");
    final Map<String, dynamic> footerMap = {
      if (initLen != null) 'initLen': initLen,
      'chunks': chunkMap,
    };
    final jsonStr = jsonEncode(footerMap);
    final jsonBytes = utf8.encode(jsonStr);
    sink.writeFromSync(jsonBytes);
    
    sink.writeFromSync(ascii.encode('SAFT_IDX'));
    final bd = ByteData(4);
    bd.setUint32(0, jsonBytes.length, Endian.big);
    sink.writeFromSync(bd.buffer.asUint8List());
    
    sink.closeSync();
    return mergedFile;
  }

  Future<File> _downloadVod(DownloadTask task, Directory taskDir, String playlistUrl, String playlistContent) async {
    final lines = playlistContent.split('\n');
    
    bool isEncrypted = false;
    String? keyUrl;
    String? ivString;
    int mediaSequence = 0;

    for (var line in lines) {
      if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        mediaSequence = int.tryParse(line.split(':')[1]) ?? 0;
      } else if (line.startsWith('#EXT-X-KEY:')) {
        if (line.contains('METHOD=AES-128')) {
          isEncrypted = true;
          final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (uriMatch != null) keyUrl = uriMatch.group(1);
          final ivMatch = RegExp(r'IV=0x([0-9a-fA-F]+)').firstMatch(line);
          if (ivMatch != null) ivString = ivMatch.group(1);
        }
      }
    }

    List<int>? aesKeyBytes;
    if (isEncrypted) {
      if (keyUrl == null) throw Exception("AES-128 key URL is missing.");
      keyUrl = Uri.parse(playlistUrl).resolve(keyUrl).toString();
      
      task.updateState(TaskState.parsing, message: "Fetching decryption key...");
      final keyRes = await _dio.get<List<int>>(keyUrl, options: Options(responseType: ResponseType.bytes));
      aesKeyBytes = keyRes.data;
      if (aesKeyBytes == null || aesKeyBytes.length != 16) {
        throw Exception("Invalid AES-128 key length.");
      }
    }

    final tsUrls = <String>[];
    final segmentDurations = <double>[];
    String? initSegmentUrl;

    for (var line in lines) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) {
        if (line.startsWith('#EXTINF:')) {
          final val = line.substring(8).split(',')[0];
          segmentDurations.add(double.tryParse(val) ?? 10.0);
        } else if (line.startsWith('#EXT-X-MAP:')) {
          final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (uriMatch != null) {
            initSegmentUrl = Uri.parse(playlistUrl).resolve(uriMatch.group(1)!).toString();
          }
        }
        continue;
      }
      if (line.startsWith('http')) {
        tsUrls.add(line);
      } else {
        tsUrls.add(Uri.parse(playlistUrl).resolve(line).toString());
      }
    }

    if (tsUrls.isEmpty) {
      throw Exception("No video segments found in M3U8");
    }

    task.updateState(TaskState.downloading, message: "Downloading segments (0/${tsUrls.length})...");
    
    int downloadedCount = 0;
    final totalSegments = tsUrls.length;
    final segmentFiles = List<File?>.filled(totalSegments, null);

    Future<void> downloadWorker(int workerId, Iterator<MapEntry<int, String>> iterator) async {
      while (iterator.moveNext()) {
        final entry = iterator.current;
        final index = entry.key;
        final url = entry.value;

        final segmentFile = File(p.join(taskDir.path, 'segment_$index.ts'));
        
        int retries = 3;
        while (retries > 0) {
          try {
            if (isEncrypted && aesKeyBytes != null) {
              final res = await _dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
              List<int> chunkBytes = res.data!;
              
              int seqNum = mediaSequence + index;
              Uint8List currentIv;
              if (ivString != null) {
                String hex = ivString!.padLeft(32, '0');
                currentIv = Uint8List.fromList(List.generate(16, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16)));
              } else {
                final ByteData bd = ByteData(16);
                bd.setUint64(8, seqNum);
                currentIv = bd.buffer.asUint8List();
              }

              final key = enc.Key(Uint8List.fromList(aesKeyBytes));
              final iv = enc.IV(currentIv);
              final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: 'PKCS7'));
              try {
                final decrypted = encrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(chunkBytes)), iv: iv);
                await segmentFile.writeAsBytes(decrypted);
              } catch (padErr) {
                final noPadEncrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: null));
                final decrypted = noPadEncrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(chunkBytes)), iv: iv);
                await segmentFile.writeAsBytes(decrypted);
              }
            } else {
              await _dio.download(url, segmentFile.path);
            }
            
            segmentFiles[index] = segmentFile;
            break;
          } catch (e) {
            retries--;
            if (retries == 0) throw Exception("Failed to download segment $index: $e");
            await Future.delayed(const Duration(seconds: 1));
          }
        }

        downloadedCount++;
        task.updateProgress(downloadedCount / totalSegments);
        task.updateState(TaskState.downloading, message: "Downloading segments ($downloadedCount/$totalSegments)...");
      }
    }

    final iterator = tsUrls.asMap().entries.iterator;
    final workers = List.generate(5, (i) => downloadWorker(i, iterator));
    await Future.wait(workers);

    task.updateState(TaskState.merging, message: "Merging video segments...");
    final mergedFile = File(p.join(taskDir.path, 'merged_video.ts'));
    if (await mergedFile.exists()) await mergedFile.delete();
    
    final sink = mergedFile.openSync(mode: FileMode.writeOnlyAppend);
    List<Map<String, dynamic>> chunkMap = [];
    int? initLen;

    if (initSegmentUrl != null) {
      try {
        final initRes = await _dio.get<List<int>>(initSegmentUrl, options: Options(responseType: ResponseType.bytes));
        final initBytes = initRes.data!;
        sink.writeFromSync(initBytes);
        initLen = initBytes.length;
      } catch (e) {
        debugPrint("Failed to download VOD init segment: $e");
      }
    }
    
    for (int i = 0; i < segmentFiles.length; i++) {
      final f = segmentFiles[i];
      if (f == null) throw Exception("Missing segment $i");
      final bytes = await f.readAsBytes();
      sink.writeFromSync(bytes);
      chunkMap.add({
        'dur': i < segmentDurations.length ? segmentDurations[i] : 10.0,
        'len': bytes.length,
      });
      await f.delete();
    }
    
    final Map<String, dynamic> footerMap = {
      if (initLen != null) 'initLen': initLen,
      'chunks': chunkMap,
    };
    final jsonStr = jsonEncode(footerMap);
    final jsonBytes = utf8.encode(jsonStr);
    sink.writeFromSync(jsonBytes);
    
    sink.writeFromSync(ascii.encode('SAFT_IDX'));
    final bd = ByteData(4);
    bd.setUint32(0, jsonBytes.length, Endian.big);
    sink.writeFromSync(bd.buffer.asUint8List());
    
    sink.closeSync();

    return mergedFile;
  }
}
