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
    var offset = 0;
    var buffer = new BytesBuffer();

    while (offset < data.length) {
      var header = parseMemberHeader(data, offset);
      var payloadStart = header.nextOffset;
      if (payloadStart > data.length - 8) {
        throw "Invalid gzip stream: truncated payload";
      }

      var payload = ByteFormat.slice(data, payloadStart, data.length - payloadStart);
      var decoder = new DeflateRFCStreamDecoder();
      var memberOutput = decoder.write(payload);
      var memberTail = decoder.finish();
      var memberBytes = concatBytes(memberOutput, memberTail);
      var unread = decoder.getUnreadInput();
      var consumedPayloadLength = payload.length - unread.length;
      var trailerOffset = payloadStart + consumedPayloadLength;

      if (trailerOffset + 8 > data.length) {
        throw "Invalid gzip stream: truncated trailer";
      }

      var expectedCrc = ByteFormat.readUInt32LE(data, trailerOffset);
      var expectedSize = ByteFormat.readUInt32LE(data, trailerOffset + 4);
      var actualCrc = Crc32.make(memberBytes);

      if (actualCrc != expectedCrc) {
        throw "Invalid gzip stream: CRC32 mismatch";
      }
      if ((memberBytes.length & 0xFFFFFFFF) != expectedSize) {
        throw "Invalid gzip stream: size mismatch";
      }

      buffer.addBytes(memberBytes, 0, memberBytes.length);
      offset = trailerOffset + 8;
    }

    return buffer.getBytes();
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

  private static function parseMemberHeader(data: Bytes, offset: Int): { nextOffset: Int, flags: Int } {
    if (offset + 10 > data.length) {
      throw "Invalid gzip stream: too short";
    }
    if (data.get(offset) != ID1 || data.get(offset + 1) != ID2) {
      throw "Invalid gzip stream: bad magic";
    }
    if (data.get(offset + 2) != CM_DEFLATE) {
      throw "Invalid gzip stream: unsupported compression method";
    }

    var flags = data.get(offset + 3);
    if ((flags & 0xE0) != 0) {
      throw "Invalid gzip stream: reserved flags set";
    }

    var position = offset + 10;
    if ((flags & 0x04) != 0) {
      if (position + 2 > data.length) {
        throw "Invalid gzip stream: truncated extra field";
      }
      var xlen = ByteFormat.readUInt16LE(data, position);
      position += 2;
      if (position + xlen > data.length) {
        throw "Invalid gzip stream: truncated extra field";
      }
      position += xlen;
    }
    if ((flags & 0x08) != 0) {
      position = skipZeroTerminatedField(data, position);
    }
    if ((flags & 0x10) != 0) {
      position = skipZeroTerminatedField(data, position);
    }
    if ((flags & 0x02) != 0) {
      if (position + 2 > data.length) {
        throw "Invalid gzip stream: truncated header crc";
      }
      var expectedHeaderCrc = ByteFormat.readUInt16LE(data, position);
      var actualHeaderCrc = Crc32.make(ByteFormat.slice(data, offset, position - offset)) & 0xFFFF;
      if (actualHeaderCrc != expectedHeaderCrc) {
        throw "Invalid gzip stream: header crc mismatch";
      }
      position += 2;
    }

    return {
      nextOffset: position,
      flags: flags
    };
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
