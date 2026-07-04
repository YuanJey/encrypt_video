import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'crypto_service.dart';
import 'storage_service.dart';
import 'task_manager.dart';
import 'm3u8_downloader.dart';
import '../models/download_task.dart';

class DownloadService {
  static final DownloadService _instance = DownloadService._internal();

  factory DownloadService() {
    return _instance;
  }

  DownloadService._internal();

  final Dio _dio = Dio();
  final M3U8Downloader _m3u8Downloader = M3U8Downloader();

  Future<DownloadTask?> startDownloadAndEncrypt(BuildContext? context, String url, {String? titlePrefix}) async {
    final fileName = Uri.parse(url).pathSegments.last;
    final cleanFileName = fileName.isEmpty ? "video" : fileName.split('?').first;
    var baseName = p.basenameWithoutExtension(cleanFileName);
    if (baseName.isEmpty || baseName == 'index' || baseName == 'playlist') {
      baseName = 'video';
    }
    final isM3U8 = url.contains('.m3u8') || url.contains('.ts');
    final ext = isM3U8 ? '.ts' : '.mp4';
    
    final timestamp = DateTime.now().millisecondsSinceEpoch.toString().substring(5);
    final prefix = titlePrefix ?? '';
    final targetFileName = '$prefix${baseName}_$timestamp$ext.enc';

    // 1. Pick destination folder FIRST, so user doesn't have to wait.
    final destPath = await StorageService.pickExternalFolderAndCreateFile(targetFileName);
    if (destPath == null) {
      return null; // User cancelled
    }

    // 2. Create Task
    final taskId = const Uuid().v4();
    final task = DownloadTask(id: taskId, url: url, fileName: targetFileName);
    TaskManager().addTask(task);

    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Task added: $targetFileName. Check Task Center.')),
      );
    }

    // 3. Run Pipeline Async
    _runPipeline(task, destPath);
    return task;
  }

  Future<void> _runPipeline(DownloadTask task, String destPath) async {
    File? sourceFile;
    try {
      if (task.url.contains('.m3u8')) {
        // M3U8 Flow
        sourceFile = await _m3u8Downloader.downloadAndMerge(task);
      } else {
        // Single File Flow
        task.updateState(TaskState.downloading, message: "Downloading...");
        final tempDir = await getTemporaryDirectory();
        final tempFilePath = p.join(tempDir.path, task.id + '.temp');
        
        await _dio.download(
          task.url,
          tempFilePath,
          onReceiveProgress: (received, total) {
            if (total != -1) {
              task.updateProgress(received / total);
            }
          },
        );
        sourceFile = File(tempFilePath);
      }

      // Encrypting Phase
      task.updateState(TaskState.encrypting, message: "Encrypting to U-Disk...");
      task.updateProgress(0); // Indeterminate or just 0 for now
      
      await CryptoService.encryptFile(sourceFile, destPath);
      
      task.updateState(TaskState.completed, message: "Completed");
      task.updateProgress(1.0);

    } catch (e) {
      task.setError(e.toString());
      // Try to clean up the empty .enc file if it failed
      StorageService.releaseExternalFile(destPath);
    } finally {
      // Cleanup Temp files
      if (sourceFile != null && await sourceFile.exists()) {
        await sourceFile.delete();
      }
      StorageService.releaseExternalFile(destPath);
    }
  }
}
