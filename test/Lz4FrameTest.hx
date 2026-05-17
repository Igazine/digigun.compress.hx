import digigun.compress.algorithms.Lz4Frame;
import haxe.io.Bytes;
import haxe.io.Path;
import sys.io.File;

class Lz4FrameTest {
  public static function main(): Void {
    trace("=== LZ4 Frame Test ===");

    testRoundTrip();
    testStreamingRoundTrip();
    testStreamingFixtureDecode();
    testCompressedBlockEmission();
    testConcatenatedFrames();
    testExternalFixture("samples/demo.md.lz4", "samples/demo.md");
    testExternalFixture("samples/demo2.txt.lz4", "samples/demo2.txt");
    testExternalFixture("samples/tiny.txt.lz4", "samples/tiny.txt");
    testExternalFixture("samples/binary.bin.lz4", "samples/binary.bin");
    testExternalFixture("samples/repetitive.txt.lz4", "samples/repetitive.txt");
    testExternalFixture("samples/demo.md.blockdep_checksum.lz4", "samples/demo.md");
    testExternalFixture("samples/repetitive.txt.blockdep_checksum.lz4", "samples/repetitive.txt");

    trace("✓ LZ4 frame tests passed");
  }

  private static function testRoundTrip(): Void {
    var codec = new Lz4Frame();
    var payload = buildPayload();
    var compressed = codec.compress(payload);
    var restored = codec.decompress(compressed);

    if (!bytesEqual(payload, restored)) {
      throw "LZ4 frame round-trip mismatch";
    }
  }

  private static function testCompressedBlockEmission(): Void {
    var codec = new Lz4Frame();
    var payload = Bytes.ofString(repeat("ABCDABCDABCDABCDABCDABCDABCDABCD", 512));
    var compressed = codec.compress(payload);
    var firstBlockHeader = readUInt32LE(compressed, 15);

    if ((firstBlockHeader & 0x80000000) != 0) {
      throw "Expected a compressed LZ4 block for highly compressible input";
    }

    if (compressed.length >= payload.length) {
      throw "Expected compressed LZ4 output to be smaller than the payload";
    }
  }

  private static function testStreamingRoundTrip(): Void {
    var codec = new Lz4Frame();
    var payload = buildPayload();
    var encoder = codec.createEncoder();
    var decoder = codec.createDecoder();
    var compressed = concatBytes(encoder.write(slice(payload, 0, 7000)), encoder.write(slice(payload, 7000, payload.length - 7000)));
    compressed = concatBytes(compressed, encoder.finish());
    var restored = concatBytes(decoder.write(slice(compressed, 0, 31)), decoder.write(slice(compressed, 31, compressed.length - 31)));
    restored = concatBytes(restored, decoder.finish());

    if (!bytesEqual(payload, restored)) {
      throw "LZ4 streaming round-trip mismatch";
    }
  }

  private static function testStreamingFixtureDecode(): Void {
    var codec = new Lz4Frame();
    var decoder = codec.createDecoder();
    var compressed = File.getBytes("samples/demo.md.lz4");
    var original = File.getBytes("samples/demo.md");
    var restored = Bytes.alloc(0);
    var offset = 0;

    while (offset < compressed.length) {
      var chunkLength = 7;
      if (chunkLength > compressed.length - offset) {
        chunkLength = compressed.length - offset;
      }
      restored = concatBytes(restored, decoder.write(slice(compressed, offset, chunkLength)));
      offset += chunkLength;
    }

    restored = concatBytes(restored, decoder.finish());
    if (!bytesEqual(original, restored)) {
      throw "LZ4 streaming fixture mismatch";
    }

    var blockDependent = File.getBytes("samples/demo.md.blockdep_checksum.lz4");
    var dependentRestored = Bytes.alloc(0);
    offset = 0;
    decoder = codec.createDecoder();
    while (offset < blockDependent.length) {
      var chunkLength = 5;
      if (chunkLength > blockDependent.length - offset) {
        chunkLength = blockDependent.length - offset;
      }
      dependentRestored = concatBytes(dependentRestored, decoder.write(slice(blockDependent, offset, chunkLength)));
      offset += chunkLength;
    }
    dependentRestored = concatBytes(dependentRestored, decoder.finish());
    if (!bytesEqual(original, dependentRestored)) {
      throw "LZ4 streaming dependent fixture mismatch";
    }
  }

  private static function testConcatenatedFrames(): Void {
    var codec = new Lz4Frame();
    var left = Bytes.ofString("frame-left\n");
    var right = Bytes.ofString("frame-right\n");
    var combined = concatBytes(codec.compress(left), codec.compress(right));

    var restored = codec.decompress(combined);
    if (!bytesEqual(concatBytes(left, right), restored)) {
      throw "LZ4 concatenated frame mismatch";
    }

    var decoder = codec.createDecoder();
    var streamed = concatBytes(
      decoder.write(slice(combined, 0, 9)),
      decoder.write(slice(combined, 9, combined.length - 9))
    );
    streamed = concatBytes(streamed, decoder.finish());
    if (!bytesEqual(concatBytes(left, right), streamed)) {
      throw "LZ4 concatenated streaming frame mismatch";
    }
  }

  private static function testExternalFixture(compressedPath: String, originalPath: String): Void {
    var codec = new Lz4Frame();
    var compressed = File.getBytes(compressedPath);
    var original = File.getBytes(originalPath);
    var restored = codec.decompress(compressed);

    if (!bytesEqual(original, restored)) {
      throw "LZ4 fixture mismatch for " + Path.withoutDirectory(compressedPath);
    }
  }

  private static function buildPayload(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...3000) {
      buffer.add("lz4:");
      buffer.add(Std.string(i % 37));
      buffer.add(":");
      if ((i % 9) == 0) {
        buffer.add("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
      } else if ((i % 7) == 0) {
        buffer.add("0123456789abcdef0123456789abcdef");
      } else {
        buffer.add("The quick brown fox jumps over the lazy dog.");
      }
      buffer.add("\n");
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

  private static function repeat(value: String, count: Int): String {
    var buffer = new StringBuf();
    for (_ in 0...count) {
      buffer.add(value);
    }
    return buffer.toString();
  }

  private static function readUInt32LE(data: Bytes, offset: Int): Int {
    return data.get(offset)
      | (data.get(offset + 1) << 8)
      | (data.get(offset + 2) << 16)
      | (data.get(offset + 3) << 24);
  }

  private static function slice(data: Bytes, offset: Int, length: Int): Bytes {
    var result = Bytes.alloc(length);
    for (i in 0...length) {
      result.set(i, data.get(offset + i));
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
}
