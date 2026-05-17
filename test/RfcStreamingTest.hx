import digigun.compress.ICompressor;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.algorithms.DeflateRFC;
import digigun.compress.algorithms.GzipRFC;
import digigun.compress.algorithms.ZlibRFC;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import sys.io.File;

class RfcStreamingTest {
  public static function main() {
    trace("=== RFC Streaming Test ===");

    testDeflateStreamRoundTrip();
    testZlibStreamRoundTrip();
    testGzipStreamRoundTrip();
    testFlushProgress();
    testExternalFixtureStreamingDecode();
    testInvalidStreamingHeaders();
    testConcatenatedGzipMembers();
    testGzipHeaderCrc();

    trace("✓ RFC streaming tests passed");
  }

  private static function testDeflateStreamRoundTrip(): Void {
    var codec: ICompressor = new DeflateRFC(6);
    var payload = buildPayload();
    var compressed = encodeInChunks(codec, payload, [1, 7, 13, 5, 29, 3, 64]);
    var restored = decodeInChunks(codec, compressed, [2, 11, 17, 5, 31, 7]);
    assertBytesEqual(payload, restored, "streaming deflate round-trip");
  }

  private static function testZlibStreamRoundTrip(): Void {
    var codec: ICompressor = new ZlibRFC(6);
    var payload = buildPayload();
    var compressed = encodeInChunks(codec, payload, [9, 4, 21, 8, 55, 2]);
    var restored = decodeInChunks(codec, compressed, [3, 7, 19, 6, 27, 4]);
    assertBytesEqual(payload, restored, "streaming zlib round-trip");
  }

  private static function testGzipStreamRoundTrip(): Void {
    var codec: ICompressor = new GzipRFC(6);
    var payload = buildPayload();
    var compressed = encodeInChunks(codec, payload, [16, 5, 9, 33, 4, 80]);
    var restored = decodeInChunks(codec, compressed, [1, 8, 12, 20, 6, 50]);
    assertBytesEqual(payload, restored, "streaming gzip round-trip");
  }

  private static function testExternalFixtureStreamingDecode(): Void {
    var deflate: ICompressor = new DeflateRFC();
    var zlib: ICompressor = new ZlibRFC();
    var gzip: ICompressor = new GzipRFC();

    assertBytesEqual(
      File.getBytes("samples/demo.md"),
      decodeInChunks(deflate, File.getBytes("samples/demo.md.deflate"), [1, 2, 5, 3, 7, 11]),
      "streaming deflate fixture"
    );
    assertBytesEqual(
      File.getBytes("samples/demo.md"),
      decodeInChunks(zlib, File.getBytes("samples/demo.md.zlib"), [2, 4, 3, 9, 5, 8]),
      "streaming zlib fixture"
    );

    assertBytesEqual(
      File.getBytes("samples/demo.md"),
      decodeInChunks(gzip, File.getBytes("samples/demo.md.gzip"), [2, 1, 6, 4, 10, 12]),
      "streaming gzip fixture"
    );
  }

  private static function testFlushProgress(): Void {
    assertFlushProgress(new DeflateRFC(6), "deflate");
    assertFlushProgress(new ZlibRFC(6), "zlib");
    assertFlushProgress(new GzipRFC(6), "gzip");
  }

  private static function testInvalidStreamingHeaders(): Void {
    assertThrows(function() {
      new ZlibRFC().createDecoder().finish();
    }, "too short");

    var gzipBadFlags = Bytes.ofHex("1f8b0820000000000000");
    assertThrows(function() {
      new GzipRFC().createDecoder().write(gzipBadFlags);
    }, "reserved flags");
  }

  private static function testConcatenatedGzipMembers(): Void {
    var left = Bytes.ofString("stream-left\n");
    var right = Bytes.ofString("stream-right\n");
    var combined = concatBytes(GzipRFC.encode(left, 6), GzipRFC.encode(right, 6));
    var restored = decodeInChunks(new GzipRFC(6), combined, [1, 2, 3, 4, 5, 6, 7]);
    assertBytesEqual(concatBytes(left, right), restored, "streaming concatenated gzip members");
  }

  private static function testGzipHeaderCrc(): Void {
    var payload = Bytes.ofString("stream fhcrc payload");
    var decoder = new GzipRFC().createDecoder();
    var encoded = buildGzipWithHeaderCrc(payload);
    var restored = concatBytes(
      decoder.write(sliceBytes(encoded, 0, 5)),
      decoder.write(sliceBytes(encoded, 5, encoded.length - 5))
    );
    restored = concatBytes(restored, decoder.finish());
    assertBytesEqual(payload, restored, "streaming gzip header crc");
  }

  private static function encodeInChunks(codec: ICompressor, data: Bytes, chunkPattern: Array<Int>): Bytes {
    var encoder: IStreamingEncoder = codec.createEncoder();
    var buffer = new BytesBuffer();
    var offset = 0;
    var patternIndex = 0;

    while (offset < data.length) {
      var chunkLength = chunkPattern[patternIndex % chunkPattern.length];
      if (chunkLength > data.length - offset) {
        chunkLength = data.length - offset;
      }

      var chunk = sliceBytes(data, offset, chunkLength);
      var encoded = encoder.write(chunk);
      buffer.addBytes(encoded, 0, encoded.length);
      offset += chunkLength;
      patternIndex++;
    }

    var tail = encoder.finish();
    buffer.addBytes(tail, 0, tail.length);
    return buffer.getBytes();
  }

  private static function decodeInChunks(codec: ICompressor, data: Bytes, chunkPattern: Array<Int>): Bytes {
    var decoder: IStreamingDecoder = codec.createDecoder();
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

  private static function assertFlushProgress(codec: ICompressor, label: String): Void {
    var encoder = codec.createEncoder();
    var decoder = codec.createDecoder();

    var first = Bytes.ofString("first streamed segment ");
    var second = Bytes.ofString("and the second segment");

    var firstCompressed = encoder.write(first);
    var flushed = encoder.flush();
    var firstInput = concatBytes(firstCompressed, flushed);
    var firstDecoded = decoder.write(firstInput);
    assertBytesEqual(first, firstDecoded, label + " flush progress");

    var secondCompressed = encoder.write(second);
    var finalCompressed = encoder.finish();
    var secondInput = concatBytes(secondCompressed, finalCompressed);
    var secondDecoded = decoder.write(secondInput);
    var tail = decoder.finish();
    assertBytesEqual(second, concatBytes(secondDecoded, tail), label + " post-flush completion");
  }

  private static function buildPayload(): Bytes {
    var text = "Streaming compression in Haxe should support small writes, incremental reads, and real DEFLATE-compatible output.\n";
    var buffer = new BytesBuffer();
    for (i in 0...128) {
      buffer.addString(text);
      buffer.addString("line-" + i + ":");
      buffer.addString((i % 9 == 0) ? "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n" : "abcdef0123456789abcdef0123456789\n");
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
}
