import digigun.compress.algorithms.LzmaAlone;
import haxe.io.Bytes;
import haxe.io.Path;
import sys.io.File;

class LzmaAloneInteropTest {
  public static function main(): Void {
    trace("=== LZMA Alone Interop Test ===");

    testFixture("samples/demo.md.lzma", "samples/demo.md");
    testFixture("samples/demo2.txt.lzma", "samples/demo2.txt");
    testFixture("samples/tiny.txt.lzma", "samples/tiny.txt");
    testFixture("samples/binary.bin.lzma", "samples/binary.bin");
    testFixture("samples/repetitive.txt.lzma", "samples/repetitive.txt");
    testFixture("samples/demo.md.gzip.lzma", "samples/demo.md.gzip");
    testUnknownSizeTrailingBytes();

    trace("✓ LZMA alone interop tests passed");
  }

  private static function testFixture(compressedPath: String, originalPath: String): Void {
    var codec = new LzmaAlone();
    var compressed = File.getBytes(compressedPath);
    var original = File.getBytes(originalPath);
    var restored = codec.decompress(compressed);

    if (!bytesEqual(original, restored)) {
      throw "LZMA fixture mismatch for " + Path.withoutDirectory(compressedPath);
    }
  }

  private static function testUnknownSizeTrailingBytes(): Void {
    var codec = new LzmaAlone();
    var fixture = File.getBytes("samples/tiny.txt.lzma");
    var modified = Bytes.alloc(fixture.length + 1);

    for (i in 0...fixture.length) {
      modified.set(i, fixture.get(i));
    }
    for (i in 5...13) {
      modified.set(i, 0xFF);
    }
    modified.set(fixture.length, 0);

    var thrown = false;
    try {
      codec.decompress(modified);
    } catch (error: Dynamic) {
      thrown = Std.string(error).toLowerCase().indexOf("trailing bytes") != -1;
      if (!thrown) {
        throw "Unexpected error: " + error;
      }
    }

    if (!thrown) {
      throw "Expected LZMA trailing-byte rejection for unknown-size stream";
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
