import digigun.compress.algorithms.DeflateRFC;
import haxe.io.Bytes;
import sys.FileSystem;
import sys.io.File;

class RfcDeflateInteroperabilityTest {
  public static function main(): Void {
    trace("=== RFC DEFLATE Interoperability Test ===");

    var deflate = new DeflateRFC();
    testFixture(deflate, "samples/test_uncompressed.deflate", Bytes.ofString("Hello"));
    testFixture(deflate, "samples/test_fixed_huffman.deflate", Bytes.ofString("AAAABBBBCCCCDDDDEEEEFFFFGGGGHHHHIIIIJJJJ"));
    testFixtureAgainstFile(deflate, "samples/demo.md.deflate", "samples/demo.md");
    testFixtureAgainstFile(deflate, "samples/demo2.txt.deflate", "samples/demo2.txt");
    testFixtureAgainstFile(deflate, "samples/tiny.txt.deflate.l1", "samples/tiny.txt");
    testFixtureAgainstFile(deflate, "samples/tiny.txt.deflate.l6", "samples/tiny.txt");
    testFixtureAgainstFile(deflate, "samples/tiny.txt.deflate.l9", "samples/tiny.txt");
    testFixtureAgainstFile(deflate, "samples/binary.bin.deflate.l1", "samples/binary.bin");
    testFixtureAgainstFile(deflate, "samples/binary.bin.deflate.l6", "samples/binary.bin");
    testFixtureAgainstFile(deflate, "samples/binary.bin.deflate.l9", "samples/binary.bin");
    testFixtureAgainstFile(deflate, "samples/repetitive.txt.deflate.l1", "samples/repetitive.txt");
    testFixtureAgainstFile(deflate, "samples/repetitive.txt.deflate.l6", "samples/repetitive.txt");
    testFixtureAgainstFile(deflate, "samples/repetitive.txt.deflate.l9", "samples/repetitive.txt");
    testFixtureAgainstFile(deflate, "samples/tiny.txt.deflate.perl.l6", "samples/tiny.txt");
    testFixtureAgainstFile(deflate, "samples/binary.bin.deflate.perl.l6", "samples/binary.bin");
    testFixtureAgainstFile(deflate, "samples/repetitive.txt.deflate.perl.l6", "samples/repetitive.txt");

    trace("✓ RFC DEFLATE interoperability tests passed");
  }

  private static function testFixtureAgainstFile(deflate: DeflateRFC, compressedPath: String, originalPath: String): Void {
    if (!FileSystem.exists(compressedPath) || !FileSystem.exists(originalPath)) {
      throw "Missing fixture: " + compressedPath + " or " + originalPath;
    }

    var compressed = File.getBytes(compressedPath);
    var original = File.getBytes(originalPath);
    var decoded = deflate.decompress(compressed);

    if (!bytesEqual(original, decoded)) {
      throw "Interop mismatch for " + compressedPath;
    }
  }

  private static function testFixture(deflate: DeflateRFC, compressedPath: String, expected: Bytes): Void {
    if (!FileSystem.exists(compressedPath)) {
      throw "Missing fixture: " + compressedPath;
    }

    var decoded = deflate.decompress(File.getBytes(compressedPath));
    if (!bytesEqual(decoded, expected)) {
      throw "Interop mismatch for " + compressedPath;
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
