import digigun.compress.algorithms.Snappy;
import haxe.io.Bytes;

class SnappyTest {
  public static function main(): Void {
    trace("=== Snappy Test ===");

    testRoundTrip();
    testKnownLiteralVector();
    testKnownCopyVector();
    testInvalidOffset();

    trace("✓ Snappy tests passed");
  }

  private static function testRoundTrip(): Void {
    var codec = new Snappy();
    var payload = buildPayload();
    var compressed = codec.compress(payload);
    var restored = codec.decompress(compressed);

    if (!bytesEqual(payload, restored)) {
      throw "Snappy round-trip mismatch";
    }
  }

  private static function testKnownLiteralVector(): Void {
    var codec = new Snappy();
    var encoded = Bytes.ofHex("051068656c6c6f");
    var restored = codec.decompress(encoded);
    var expected = Bytes.ofString("hello");

    if (!bytesEqual(expected, restored)) {
      throw "Snappy literal vector mismatch";
    }
  }

  private static function testKnownCopyVector(): Void {
    var codec = new Snappy();
    var encoded = Bytes.ofHex("080461620902");
    var restored = codec.decompress(encoded);
    var expected = Bytes.ofString("abababab");

    if (!bytesEqual(expected, restored)) {
      throw "Snappy copy vector mismatch";
    }
  }

  private static function testInvalidOffset(): Void {
    var codec = new Snappy();
    var thrown = false;
    try {
      codec.decompress(Bytes.ofHex("040102"));
    } catch (_: Dynamic) {
      thrown = true;
    }

    if (!thrown) {
      throw "Expected invalid Snappy offset to be rejected";
    }
  }

  private static function buildPayload(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...2500) {
      buffer.add("snappy:");
      buffer.add(Std.string(i % 31));
      buffer.add(":");
      if ((i % 11) == 0) {
        buffer.add("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
      } else if ((i % 7) == 0) {
        buffer.add("0123456789abcdef0123456789abcdef");
      } else {
        buffer.add("The quick brown fox jumps over the lazy dog.");
      }
      buffer.add("\n");
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function bytesEqual(left: Bytes, right: Bytes): Bool {
    if (left.length != right.length) {
      return false;
    }
    for (i in 0...left.length) {
      if (left.get(i) != right.get(i)) {
        return false;
      }
    }
    return true;
  }
}
