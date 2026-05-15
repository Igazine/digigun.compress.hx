import digigun.compress.algorithms.HuffmanRFC;
import digigun.compress.algorithms.LZ77RFC;
import digigun.compress.algorithms.rfc1951.RfcBitReader;
import digigun.compress.algorithms.rfc1951.RfcBitWriter;
import digigun.compress.algorithms.rfc1951.RfcLZ77.RfcLZ77Token;
import haxe.io.Bytes;

class RfcComponentsTest {
  public static function main(): Void {
    trace("=== RFC Component Test ===");
    testFixedHuffmanRoundTrip();
    testLz77Tokenization();
    trace("✓ RFC component tests passed");
  }

  private static function testFixedHuffmanRoundTrip(): Void {
    var codec = HuffmanRFC.createFixedLiteralLengthCodec();
    var writer = new RfcBitWriter();
    var symbols = [65, 66, 67, 256];

    for (symbol in symbols) {
      codec.encodeSymbol(writer, symbol);
    }

    var reader = new RfcBitReader(writer.getBytes());
    for (symbol in symbols) {
      var decoded = codec.decodeSymbol(reader);
      if (decoded != symbol) {
        throw "Fixed Huffman mismatch. Expected " + symbol + ", got " + decoded;
      }
    }
  }

  private static function testLz77Tokenization(): Void {
    var lz77 = new LZ77RFC();
    var input = Bytes.ofString("abcabcabcabcabcxyzxyzxyz");
    var tokens = lz77.tokenize(input);
    var reconstructed = lz77.reconstruct(tokens);
    var sawMatch = false;

    for (token in tokens) {
      switch (token) {
        case Match(_, _):
          sawMatch = true;
        case Literal(_):
      }
    }

    if (!sawMatch) {
      throw "Expected at least one LZ77 match token";
    }

    if (!bytesEqual(input, reconstructed)) {
      throw "LZ77 reconstruction mismatch";
    }
  }

  private static function bytesEqual(a: Bytes, b: Bytes): Bool {
    if (a.length != b.length) {
      return false;
    }

    for (i in 0...a.length) {
      if (a.get(i) != b.get(i)) {
        return false;
      }
    }

    return true;
  }
}
