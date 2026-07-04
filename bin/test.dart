import 'package:file_picker/file_picker.dart';
import 'package:pointycastle/export.dart' as pc;

void main() {
  FilePicker.platform;
  pc.SICBlockCipher(pc.AESEngine(), 16); // try 16?
}
