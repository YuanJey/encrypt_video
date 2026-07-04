import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';

class CryptoService {
  static final _defaultKeyString = 'my32lengthsupersecretnooneknows1'; // fallback
  static final _ivString = '8bytesiv8bytesiv'; // static 16 bytes IV
  
  static const int _maxEncryptLength = 2 * 1024 * 1024; // 2 MB
  static final List<int> _magicHeader = ascii.encode('SAFT'); // 4 bytes

  static Future<pc.ParametersWithIV<pc.KeyParameter>> _getParams() async {
    final prefs = await SharedPreferences.getInstance();
    String keyStr = prefs.getString('custom_encryption_key') ?? _defaultKeyString;
    if (keyStr.isEmpty) keyStr = _defaultKeyString;
    
    // Hash the key string using SHA-256 to generate an exact 32-byte (256-bit) secure key
    final inputBytes = utf8.encode(keyStr);
    final digest = pc.SHA256Digest();
    final keyBytes = digest.process(Uint8List.fromList(inputBytes));
    
    final ivBytes = encrypt.IV.fromUtf8(_ivString).bytes;
    return pc.ParametersWithIV(pc.KeyParameter(keyBytes), ivBytes);
  }

  /// In-memory decryption for a small chunk (used by LocalVideoServer)
  static Future<Uint8List> decryptChunk(Uint8List encryptedData) async {
    final engine = pc.StreamCipher('AES/SIC');
    final params = await _getParams();
    engine.init(false, params);
    
    final outBlock = Uint8List(encryptedData.length);
    for(int i=0; i<encryptedData.length; i++){
      outBlock[i] = engine.returnByte(encryptedData[i]);
    }
    return outBlock;
  }

  /// Encrypts a file block by block (Partial Encryption)
  static Future<File> encryptFile(File sourceFile, String destPath) async {
    final destFile = File(destPath);
    if (await destFile.exists()) {
      await destFile.delete();
    }
    
    final engine = pc.StreamCipher('AES/SIC');
    final params = await _getParams();
    engine.init(true, params);

    final randomAccessSource = await sourceFile.open(mode: FileMode.read);
    final fileLen = await randomAccessSource.length();
    
    final encryptLength = fileLen < _maxEncryptLength ? fileLen : _maxEncryptLength;
    
    final destSink = destFile.openWrite();
    
    // Write Header: SAFT + 8-byte length
    final headerData = ByteData(12);
    headerData.setUint8(0, _magicHeader[0]);
    headerData.setUint8(1, _magicHeader[1]);
    headerData.setUint8(2, _magicHeader[2]);
    headerData.setUint8(3, _magicHeader[3]);
    headerData.setUint64(4, encryptLength, Endian.big);
    
    destSink.add(headerData.buffer.asUint8List());

    // Encrypt the first `encryptLength` bytes
    int encryptedSoFar = 0;
    while(encryptedSoFar < encryptLength) {
      final toRead = (encryptLength - encryptedSoFar) > 65536 ? 65536 : (encryptLength - encryptedSoFar);
      final chunk = await randomAccessSource.read(toRead);
      if (chunk.isEmpty) break;
      
      final outBlock = Uint8List(chunk.length);
      for(int i=0; i<chunk.length; i++){
        outBlock[i] = engine.returnByte(chunk[i]);
      }
      destSink.add(outBlock);
      encryptedSoFar += chunk.length;
    }

    // Write the remaining plain text data without encryption (very fast)
    while(true) {
      final chunk = await randomAccessSource.read(1024 * 1024); // read 1MB at a time
      if (chunk.isEmpty) break;
      destSink.add(chunk);
    }
    
    await randomAccessSource.close();
    await destSink.flush();
    await destSink.close();
    
    return destFile;
  }

  /// Decrypts a file (Supports both Partial and Legacy Full Encryption)
  static Future<File> decryptFile(File encryptedFile, String destPath) async {
    final destFile = File(destPath);
    if (await destFile.exists()) {
      await destFile.delete();
    }

    final randomAccessSource = await encryptedFile.open(mode: FileMode.read);
    
    // Check header
    final headerBytes = await randomAccessSource.read(12);
    bool isNewFormat = false;
    int encryptLength = 0;
    
    if (headerBytes.length == 12 &&
        headerBytes[0] == _magicHeader[0] &&
        headerBytes[1] == _magicHeader[1] &&
        headerBytes[2] == _magicHeader[2] &&
        headerBytes[3] == _magicHeader[3]) {
        
        isNewFormat = true;
        final bd = ByteData.sublistView(Uint8List.fromList(headerBytes));
        encryptLength = bd.getUint64(4, Endian.big);
    } else {
        // Legacy format (full file encrypted without header)
        await randomAccessSource.setPosition(0);
        encryptLength = await randomAccessSource.length(); 
    }

    final engine = pc.StreamCipher('AES/SIC');
    final params = await _getParams();
    engine.init(false, params);
    
    final destSink = destFile.openWrite();

    // Decrypt the `encryptLength` bytes
    int decryptedSoFar = 0;
    while(decryptedSoFar < encryptLength) {
      final toRead = (encryptLength - decryptedSoFar) > 65536 ? 65536 : (encryptLength - decryptedSoFar);
      final chunk = await randomAccessSource.read(toRead);
      if (chunk.isEmpty) break;
      
      final outBlock = Uint8List(chunk.length);
      for(int i=0; i<chunk.length; i++){
        outBlock[i] = engine.returnByte(chunk[i]);
      }
      destSink.add(outBlock);
      decryptedSoFar += chunk.length;
    }

    // If new format, write remaining plain text directly (very fast)
    if (isNewFormat) {
      while(true) {
        final chunk = await randomAccessSource.read(1024 * 1024);
        if (chunk.isEmpty) break;
        destSink.add(chunk);
      }
    }

    await randomAccessSource.close();
    await destSink.flush();
    await destSink.close();

    return destFile;
  }
}
