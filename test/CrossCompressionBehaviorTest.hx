import digigun.compress.ICompressor;
import digigun.compress.algorithms.DeflateRFC;
import digigun.compress.algorithms.GzipRFC;
import digigun.compress.algorithms.Lz4Frame;
import digigun.compress.algorithms.Snappy;
import digigun.compress.algorithms.ZlibRFC;
import haxe.io.Bytes;
import sys.io.File;

class CrossCompressionBehaviorTest {
  public static function main(): Void {
    trace("=== Cross Compression Behavior Test ===");

    testCodecOnPayload(new DeflateRFC(6), "deflate", File.getBytes("samples/demo.md"), "plain text");
    testCodecOnPayload(new DeflateRFC(6), "deflate", File.getBytes("samples/demo.md.gzip"), "gzip bytes");
    testCodecOnPayload(new DeflateRFC(6), "deflate", File.getBytes("samples/demo.md.lz4"), "lz4 bytes");

    testCodecOnPayload(new ZlibRFC(6), "zlib", File.getBytes("samples/demo.md"), "plain text");
    testCodecOnPayload(new ZlibRFC(6), "zlib", File.getBytes("samples/demo.md.gzip"), "gzip bytes");
    testCodecOnPayload(new ZlibRFC(6), "zlib", File.getBytes("samples/demo.md.lz4"), "lz4 bytes");

    testCodecOnPayload(new GzipRFC(6), "gzip", File.getBytes("samples/demo.md"), "plain text");
    testCodecOnPayload(new GzipRFC(6), "gzip", File.getBytes("samples/demo.md.gzip"), "gzip bytes");
    testCodecOnPayload(new GzipRFC(6), "gzip", File.getBytes("samples/demo.md.lz4"), "lz4 bytes");

    testCodecOnPayload(new Lz4Frame(), "lz4", File.getBytes("samples/demo.md"), "plain text");
    testCodecOnPayload(new Lz4Frame(), "lz4", File.getBytes("samples/demo.md.gzip"), "gzip bytes");
    testCodecOnPayload(new Lz4Frame(), "lz4", File.getBytes("samples/demo.md.zlib"), "zlib bytes");

    testCodecOnPayload(new Snappy(), "snappy", File.getBytes("samples/demo.md"), "plain text");
    testCodecOnPayload(new Snappy(), "snappy", File.getBytes("samples/demo.md.gzip"), "gzip bytes");
    testCodecOnPayload(new Snappy(), "snappy", File.getBytes("samples/demo.md.lz4"), "lz4 bytes");

    testNestedExternalFixtureRoundTrip();

    trace("✓ Cross compression behavior tests passed");
  }

  private static function testCodecOnPayload(codec: ICompressor, codecName: String, payload: Bytes, payloadName: String): Void {
    var compressed = codec.compress(payload);
    var restored = codec.decompress(compressed);

    if (!bytesEqual(payload, restored)) {
      throw codecName + " failed on " + payloadName;
    }
  }

  private static function testNestedExternalFixtureRoundTrip(): Void {
    var codec = new GzipRFC(6);
    var nested = File.getBytes("samples/demo.md.gzip.gz");
    var original = File.getBytes("samples/demo.md.gzip");
    var restored = codec.decompress(nested);

    if (!bytesEqual(original, restored)) {
      throw "Nested gzip fixture mismatch";
    }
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
