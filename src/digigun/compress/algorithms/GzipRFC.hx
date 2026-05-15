package digigun.compress.algorithms;

import digigun.compress.ICompressionLevelSupport;
import digigun.compress.ICompressor;
import digigun.compress.IStreamingCompressionSupport;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Crc32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * RFC 1952 gzip wrapper around raw RFC 1951 DEFLATE.
 */
@:allow(digigun.compress.algorithms.GzipRFCStreamEncoder)
class GzipRFC implements ICompressor implements ICompressionLevelSupport implements IStreamingCompressionSupport {
  private static inline var ID1: Int = 0x1F;
  private static inline var ID2: Int = 0x8B;
  private static inline var CM_DEFLATE: Int = 8;

  private var deflate: DeflateRFC;

  public function new(?level: Int) {
    deflate = new DeflateRFC(level);
  }

  public static function encode(data: Bytes, ?level: Int): Bytes {
    return new GzipRFC(level).compress(data);
  }

  public static function decode(data: Bytes): Bytes {
    return new GzipRFC().decompress(data);
  }

  public function getName(): String {
    return "gzip-rfc";
  }

  public function setCompressionLevel(level: Int): Void {
    deflate.setCompressionLevel(level);
  }

  public function getCompressionLevel(): Int {
    return deflate.getCompressionLevel();
  }

  public function supportsStreaming(): Bool {
    return true;
  }

  public function createEncoder(): IStreamingEncoder {
    return new GzipRFCStreamEncoder(this, new DeflateRFCStreamEncoder(deflate));
  }

  public function createDecoder(): IStreamingDecoder {
    return new GzipRFCStreamDecoder(new DeflateRFCStreamDecoder());
  }

  public function compress(data: Bytes): Bytes {
    var buffer = new BytesBuffer();
    var compressed = deflate.compress(data);
    var crc = Crc32.make(data);

    buffer.addByte(ID1);
    buffer.addByte(ID2);
    buffer.addByte(CM_DEFLATE);
    buffer.addByte(0);
    ByteFormat.writeUInt32LE(buffer, 0);
    buffer.addByte(getExtraFlags());
    buffer.addByte(255);
    buffer.addBytes(compressed, 0, compressed.length);
    ByteFormat.writeUInt32LE(buffer, crc);
    ByteFormat.writeUInt32LE(buffer, data.length);

    return buffer.getBytes();
  }

  public function decompress(data: Bytes): Bytes {
    if (data.length < 18) {
      throw "Invalid gzip stream: too short";
    }
    if (data.get(0) != ID1 || data.get(1) != ID2) {
      throw "Invalid gzip stream: bad magic";
    }
    if (data.get(2) != CM_DEFLATE) {
      throw "Invalid gzip stream: unsupported compression method";
    }

    var flags = data.get(3);
    if ((flags & 0xE0) != 0) {
      throw "Invalid gzip stream: reserved flags set";
    }
    var offset = 10;

    if ((flags & 0x04) != 0) {
      if (offset + 2 > data.length) {
        throw "Invalid gzip stream: truncated extra field";
      }
      var xlen = data.get(offset) | (data.get(offset + 1) << 8);
      offset += 2 + xlen;
    }
    if ((flags & 0x08) != 0) {
      offset = skipZeroTerminatedField(data, offset);
    }
    if ((flags & 0x10) != 0) {
      offset = skipZeroTerminatedField(data, offset);
    }
    if ((flags & 0x02) != 0) {
      offset += 2;
    }

    if (offset > data.length - 8) {
      throw "Invalid gzip stream: truncated payload";
    }

    var deflateBytes = ByteFormat.slice(data, offset, data.length - offset - 8);
    var decompressed = deflate.decompress(deflateBytes);

    var expectedCrc = ByteFormat.readUInt32LE(data, data.length - 8);
    var expectedSize = ByteFormat.readUInt32LE(data, data.length - 4);
    var actualCrc = Crc32.make(decompressed);

    if (actualCrc != expectedCrc) {
      throw "Invalid gzip stream: CRC32 mismatch";
    }
    if ((decompressed.length & 0xFFFFFFFF) != expectedSize) {
      throw "Invalid gzip stream: size mismatch";
    }

    return decompressed;
  }

  private function getExtraFlags(): Int {
    var level = getCompressionLevel();
    if (level == 0) {
      return 0;
    }
    if (level >= 8) {
      return 2;
    }
    if (level <= 2) {
      return 4;
    }
    return 0;
  }

  private static function skipZeroTerminatedField(data: Bytes, offset: Int): Int {
    var position = offset;
    while (position < data.length && data.get(position) != 0) {
      position++;
    }
    if (position >= data.length) {
      throw "Invalid gzip stream: unterminated field";
    }
    return position + 1;
  }
}
