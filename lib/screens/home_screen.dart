
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;


import '../services/crypto_service.dart';
import '../services/storage_service.dart';
import 'player_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isProcessing = false;
  String _statusMessage = '';

  Future<void> _encryptAndExportVideo() async {
    // 1. Pick Source Video (0-copy native tunnel)
    final videoFile = await StorageService.pickVideoFile();
    if (videoFile == null) return;

    // 2. Pick Destination Folder (0-copy native tunnel)
    final baseName = p.basenameWithoutExtension(videoFile.path);
    final ext = p.extension(videoFile.path);
    final targetFileName = '$baseName$ext.enc';
    final destPath = await StorageService.pickExternalFolderAndCreateFile(targetFileName);
    if (destPath == null) {
      // User cancelled or error
      StorageService.releaseExternalFile(videoFile.path);
      return;
    }

    setState(() {
      _isProcessing = true;
      _statusMessage = 'Encrypting stream...';
    });

    try {
      // 3. Start dual-tunnel 0-copy streaming encryption
      await CryptoService.encryptFile(videoFile, destPath);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Encryption finished! Saved to external storage.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      // 4. Release both physical security bookmarks
      StorageService.releaseExternalFile(videoFile.path);
      StorageService.releaseExternalFile(destPath);
      
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusMessage = '';
        });
      }
    }
  }

  Future<void> _playEncryptedVideo() async {
    try {
      final encryptedFile = await StorageService.pickEncryptedFile();
      if (encryptedFile == null) return;

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlayerScreen(encryptedFilePath: encryptedFile.path),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.settings),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const SettingsScreen()),
            );
          },
        ),
        title: const Text('Safety Knight Video'),
      ),
      body: Center(
        child: _isProcessing
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(_statusMessage),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 280,
                    height: 60,
                    child: ElevatedButton.icon(
                      onPressed: _encryptAndExportVideo,
                      icon: const Icon(Icons.lock, size: 28),
                      label: const Text('Encrypt Video', style: TextStyle(fontSize: 18)),
                    ),
                  ),
                  const SizedBox(height: 40),
                  SizedBox(
                    width: 280,
                    height: 60,
                    child: ElevatedButton.icon(
                      onPressed: _playEncryptedVideo,
                      icon: const Icon(Icons.play_circle_fill, size: 28),
                      label: const Text('Play Encrypted Video', style: TextStyle(fontSize: 18)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
