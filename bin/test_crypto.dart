import 'package:pointycastle/export.dart' as pc;
import 'dart:typed_data';

void main() {
  final engine = pc.StreamCipher('AES/SIC');
  engine.init(true, pc.ParametersWithIV(pc.KeyParameter(Uint8List(32)), Uint8List(16)));
  print(engine.returnByte(100));
}
