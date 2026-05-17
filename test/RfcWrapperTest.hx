import digigun.compress.algorithms.GzipRFC;
import digigun.compress.algorithms.ZlibRFC;
import haxe.io.Bytes;
import sys.io.File;

class RfcWrapperTest {
  public static function main(): Void {
    trace("=== RFC Wrapper Test ===");

    testZlibRoundTrip();
    testGzipRoundTrip();
    testInvalidZlib();
    testInvalidGzip();
    testConcatenatedGzipMembers();
    testGzipHeaderCrc();
    testExternalZlib("samples/demo.md.zlib", "samples/demo.md");
    testExternalZlib("samples/demo2.txt.zlib", "samples/demo2.txt");
    testExternalZlib("samples/tiny.txt.zlib.l1", "samples/tiny.txt");
    testExternalZlib("samples/tiny.txt.zlib.l6", "samples/tiny.txt");
    testExternalZlib("samples/tiny.txt.zlib.l9", "samples/tiny.txt");
    testExternalZlib("samples/binary.bin.zlib.l1", "samples/binary.bin");
    testExternalZlib("samples/binary.bin.zlib.l6", "samples/binary.bin");
    testExternalZlib("samples/binary.bin.zlib.l9", "samples/binary.bin");
    testExternalZlib("samples/repetitive.txt.zlib.l1", "samples/repetitive.txt");
    testExternalZlib("samples/repetitive.txt.zlib.l6", "samples/repetitive.txt");
    testExternalZlib("samples/repetitive.txt.zlib.l9", "samples/repetitive.txt");
    testExternalZlib("samples/tiny.txt.zlib.perl.l6", "samples/tiny.txt");
    testExternalZlib("samples/binary.bin.zlib.perl.l6", "samples/binary.bin");
    testExternalZlib("samples/repetitive.txt.zlib.perl.l6", "samples/repetitive.txt");
    testExternalGzip("samples/demo.md.gzip", "samples/demo.md");
    testExternalGzip("samples/demo2.txt.gzip", "samples/demo2.txt");
    testExternalGzip("samples/tiny.txt.gzip.l1", "samples/tiny.txt");
    testExternalGzip("samples/tiny.txt.gzip.l6", "samples/tiny.txt");
    testExternalGzip("samples/tiny.txt.gzip.l9", "samples/tiny.txt");
    testExternalGzip("samples/binary.bin.gzip.l1", "samples/binary.bin");
    testExternalGzip("samples/binary.bin.gzip.l6", "samples/binary.bin");
    testExternalGzip("samples/binary.bin.gzip.l9", "samples/binary.bin");
    testExternalGzip("samples/repetitive.txt.gzip.l1", "samples/repetitive.txt");
    testExternalGzip("samples/repetitive.txt.gzip.l6", "samples/repetitive.txt");
    testExternalGzip("samples/repetitive.txt.gzip.l9", "samples/repetitive.txt");
    testExternalGzip("samples/tiny.txt.gzip.cli.l6", "samples/tiny.txt");
    testExternalGzip("samples/binary.bin.gzip.cli.l6", "samples/binary.bin");
    testExternalGzip("samples/repetitive.txt.gzip.cli.l6", "samples/repetitive.txt");

    trace("✓ RFC wrapper tests passed");
  }

  private static function testZlibRoundTrip(): Void {
    var data = buildData();
    var compressed = ZlibRFC.encode(data, 6);
    var restored = ZlibRFC.decode(compressed);

    if (!bytesEqual(data, restored)) {
      throw "Zlib round-trip mismatch";
    }
  }

  private static function testGzipRoundTrip(): Void {
    var data = buildData();
    var compressed = GzipRFC.encode(data, 6);
    var restored = GzipRFC.decode(compressed);

    if (!bytesEqual(data, restored)) {
      throw "Gzip round-trip mismatch";
    }
  }

  private static function testInvalidZlib(): Void {
    var invalidHeader = Bytes.ofHex("780200000000");
    var valid = ZlibRFC.encode(Bytes.ofString("trailing"), 6);
    var trailingPayload = concatBytes(valid, Bytes.ofHex("00"));

    assertThrows(function() {
      ZlibRFC.decode(invalidHeader);
    }, "header check");

    assertThrows(function() {
      ZlibRFC.decode(trailingPayload);
    }, "trailing");
  }

  private static function testInvalidGzip(): Void {
    var truncated = Bytes.ofHex("1f8b08000000000000ff");
    var reservedFlags = Bytes.ofHex("1f8b08200000000000ff010000ffff000000000000");

    assertThrows(function() {
      GzipRFC.decode(truncated);
    }, "too short");

    assertThrows(function() {
      GzipRFC.decode(reservedFlags);
    }, "reserved flags");

    var invalidHeaderCrc = buildGzipWithHeaderCrc(Bytes.ofString("fhcrc"));
    invalidHeaderCrc.set(10, invalidHeaderCrc.get(10) ^ 0x01);
    assertThrows(function() {
      GzipRFC.decode(invalidHeaderCrc);
    }, "header crc");
  }

  private static function testConcatenatedGzipMembers(): Void {
    var left = Bytes.ofString("left member\n");
    var right = Bytes.ofString("right member\n");
    var combined = concatBytes(GzipRFC.encode(left, 6), GzipRFC.encode(right, 6));
    var restored = GzipRFC.decode(combined);
    assertBytesEqual(concatBytes(left, right), restored, "concatenated gzip members");
  }

  private static function testGzipHeaderCrc(): Void {
    var payload = Bytes.ofString("header crc payload");
    var encoded = buildGzipWithHeaderCrc(payload);
    var restored = GzipRFC.decode(encoded);
    assertBytesEqual(payload, restored, "gzip header crc");
  }

  private static function testExternalGzip(compressedPath: String, originalPath: String): Void {
    var gzip = new GzipRFC(6);
    var compressed = File.getBytes(compressedPath);
    var original = File.getBytes(originalPath);
    var restored = gzip.decompress(compressed);

    if (!bytesEqual(original, restored)) {
      throw "External gzip mismatch for " + compressedPath;
    }
  }

  private static function testExternalZlib(compressedPath: String, originalPath: String): Void {
    var zlib = new ZlibRFC(6);
    var compressed = File.getBytes(compressedPath);
    var original = File.getBytes(originalPath);
    var restored = zlib.decompress(compressed);

    if (!bytesEqual(original, restored)) {
      throw "External zlib mismatch for " + compressedPath;
    }
  }

  private static function buildData(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...2500) {
      buffer.add("wrapper:");
      buffer.add(Std.string(i % 29));
      buffer.add(":");
      buffer.add("ABCDEFGHIJKLMNOPQRSTUVWXYZ");
      if ((i % 17) == 0) {
        buffer.add("rare-");
        buffer.add(Std.string(i));
      }
    }
    return Bytes.ofString(buffer.toString());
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

  private static function assertBytesEqual(expected: Bytes, actual: Bytes, label: String): Void {
    if (!bytesEqual(expected, actual)) {
      throw label + " mismatch";
    }
  }

  private static function buildGzipWithHeaderCrc(payload: Bytes): Bytes {
    var base = GzipRFC.encode(payload, 6);
    var result = Bytes.alloc(base.length + 2);

    result.set(0, base.get(0));
    result.set(1, base.get(1));
    result.set(2, base.get(2));
    result.set(3, base.get(3) | 0x02);
    for (i in 4...10) {
      result.set(i, base.get(i));
    }

    var headerCrc = haxe.crypto.Crc32.make(sliceBytes(result, 0, 10)) & 0xFFFF;
    result.set(10, headerCrc & 0xFF);
    result.set(11, (headerCrc >>> 8) & 0xFF);

    for (i in 10...base.length) {
      result.set(i + 2, base.get(i));
    }

    return result;
  }

  private static function concatBytes(left: Bytes, right: Bytes): Bytes {
    var result = Bytes.alloc(left.length + right.length);
    for (i in 0...left.length) {
      result.set(i, left.get(i));
    }
    for (i in 0...right.length) {
      result.set(left.length + i, right.get(i));
    }
    return result;
  }

  private static function sliceBytes(data: Bytes, offset: Int, length: Int): Bytes {
    var result = Bytes.alloc(length);
    for (i in 0...length) {
      result.set(i, data.get(offset + i));
    }
    return result;
  }

  private static function assertThrows(fn: Void -> Void, expectedSubstring: String): Void {
    var thrown = false;
    try {
      fn();
    } catch (error: Dynamic) {
      thrown = true;
      if (Std.string(error).toLowerCase().indexOf(expectedSubstring) == -1) {
        throw "Unexpected error: " + error;
      }
    }

    if (!thrown) {
      throw "Expected exception containing `" + expectedSubstring + "`";
    }
  }
}
