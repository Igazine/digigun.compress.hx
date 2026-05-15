import digigun.compress.ICompressor;
import digigun.compress.IStreamingDecoder;
import digigun.compress.algorithms.DeflateRFC;
import digigun.compress.algorithms.GzipRFC;
import digigun.compress.algorithms.ZlibRFC;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import sys.io.File;

class RfcStreamingAdversarialTest {
  public static function main() {
    trace("=== RFC Streaming Adversarial Test ===");

    testRepeatedFlushProgress();
    testSingleByteFixtureDecode();

    trace("✓ RFC streaming adversarial tests passed");
  }

  private static function testRepeatedFlushProgress(): Void {
    assertRepeatedFlushProgress(new DeflateRFC(6), "deflate");
    assertRepeatedFlushProgress(new ZlibRFC(6), "zlib");
    assertRepeatedFlushProgress(new GzipRFC(6), "gzip");
  }

  private static function testSingleByteFixtureDecode(): Void {
    assertBytesEqual(
      File.getBytes("samples/tiny.txt"),
      decodeInChunks(new DeflateRFC(), File.getBytes("samples/tiny.txt.deflate.l6"), [1]),
      "streaming deflate single-byte fixture"
    );
    assertBytesEqual(
      File.getBytes("samples/tiny.txt"),
      decodeInChunks(new ZlibRFC(), File.getBytes("samples/tiny.txt.zlib.l6"), [1]),
      "streaming zlib single-byte fixture"
    );
    assertBytesEqual(
      File.getBytes("samples/tiny.txt"),
      decodeInChunks(new GzipRFC(), File.getBytes("samples/tiny.txt.gzip.l6"), [1]),
      "streaming gzip single-byte fixture"
    );
  }

  private static function assertRepeatedFlushProgress(codec: ICompressor, label: String): Void {
    var encoder = codec.createEncoder();
    var decoder = codec.createDecoder();
    var segments = [
      Bytes.ofString("segment-1: abcdefghijklmnopqrstuvwxyz\n"),
      Bytes.ofString("segment-2: 012345678901234567890123456789\n"),
      Bytes.ofString("segment-3: repeated repeated repeated repeated\n")
    ];

    for (i in 0...segments.length) {
      var written = encoder.write(segments[i]);
      var flushed = encoder.flush();
      var combined = concatBytes(written, flushed);
      var decoded = decodeInChunksFromDecoder(decoder, combined, [1, 3, 2, 5]);
      assertBytesEqual(segments[i], decoded, label + " repeated flush segment " + i);
    }

    var tailInput = encoder.finish();
    var tailDecoded = decodeInChunksFromDecoder(decoder, tailInput, [1, 2, 4]);
    var finishTail = decoder.finish();
    if (tailDecoded.length != 0 || finishTail.length != 0) {
      throw label + " repeated flush produced unexpected tail output";
    }
  }

  private static function decodeInChunks(codec: ICompressor, data: Bytes, chunkPattern: Array<Int>): Bytes {
    var decoder = codec.createDecoder();
    var buffer = new BytesBuffer();
    var offset = 0;
    var patternIndex = 0;

    while (offset < data.length) {
      var chunkLength = chunkPattern[patternIndex % chunkPattern.length];
      if (chunkLength > data.length - offset) {
        chunkLength = data.length - offset;
      }

      var chunk = sliceBytes(data, offset, chunkLength);
      var decoded = decoder.write(chunk);
      buffer.addBytes(decoded, 0, decoded.length);
      offset += chunkLength;
      patternIndex++;
    }

    var tail = decoder.finish();
    buffer.addBytes(tail, 0, tail.length);
    return buffer.getBytes();
  }

  private static function decodeInChunksFromDecoder(decoder: IStreamingDecoder, data: Bytes, chunkPattern: Array<Int>): Bytes {
    var buffer = new BytesBuffer();
    var offset = 0;
    var patternIndex = 0;

    while (offset < data.length) {
      var chunkLength = chunkPattern[patternIndex % chunkPattern.length];
      if (chunkLength > data.length - offset) {
        chunkLength = data.length - offset;
      }

      var chunk = sliceBytes(data, offset, chunkLength);
      var decoded = decoder.write(chunk);
      buffer.addBytes(decoded, 0, decoded.length);
      offset += chunkLength;
      patternIndex++;
    }

    return buffer.getBytes();
  }

  private static function assertBytesEqual(expected: Bytes, actual: Bytes, label: String): Void {
    if (expected.length != actual.length) {
      throw label + " length mismatch: expected " + expected.length + ", got " + actual.length;
    }

    for (i in 0...expected.length) {
      if (expected.get(i) != actual.get(i)) {
        throw label + " byte mismatch at index " + i;
      }
    }
  }

  private static function sliceBytes(data: Bytes, offset: Int, length: Int): Bytes {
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
