import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';

import '../services/local_video_server.dart';
import '../services/storage_service.dart';
import 'package:path/path.dart' as p;

class PlayerScreen extends StatefulWidget {
  final String encryptedFilePath;

  const PlayerScreen({super.key, required this.encryptedFilePath});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  LocalVideoServer? _videoServer;
  VideoPlayerController? _videoPlayerController;
  ChewieController? _chewieController;
  
  bool _isLoading = true;
  String _errorMsg = '';

  @override
  void initState() {
    super.initState();
    _prepareAndPlay();
  }

  Future<void> _prepareAndPlay() async {
    try {
      final encryptedFile = File(widget.encryptedFilePath);
      if (!await encryptedFile.exists()) {
        throw Exception("Encrypted file not found");
      }

      // Start local stream server
      _videoServer = LocalVideoServer(encryptedFile);
      final streamUrl = await _videoServer!.start();

      // Initialize VideoPlayer with the local HTTP URL
      _videoPlayerController = VideoPlayerController.networkUrl(Uri.parse(streamUrl));
      await _videoPlayerController!.initialize();

      // Initialize Chewie UI wrapper
      _chewieController = ChewieController(
        videoPlayerController: _videoPlayerController!,
        autoPlay: true,
        looping: false,
        aspectRatio: _videoPlayerController!.value.aspectRatio,
        errorBuilder: (context, errorMessage) {
          return Center(
            child: Text(
              errorMessage,
              style: const TextStyle(color: Colors.white),
            ),
          );
        },
      );

      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMsg = e.toString();
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _videoPlayerController?.dispose();
    _chewieController?.dispose();
    _videoServer?.stop();
    // Release the physical U-disk tunnel
    StorageService.releaseExternalFile(widget.encryptedFilePath);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(p.basename(widget.encryptedFilePath)),
        backgroundColor: Colors.black54,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(color: Colors.white, fontSize: 18),
      ),
      body: Center(
        child: _isLoading
            ? const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 16),
                  Text("Buffering stream...", style: TextStyle(color: Colors.white)),
                ],
              )
            : _errorMsg.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Text("Error: $_errorMsg", style: const TextStyle(color: Colors.redAccent)),
                  )
                : SafeArea(child: Chewie(controller: _chewieController!)),
      ),
    );
  }
}
