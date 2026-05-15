package digigun.compress.algorithms;

import digigun.compress.ICompressionLevelSupport;
import digigun.compress.ICompressor;
import digigun.compress.IStreamingCompressionSupport;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Adler32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * RFC 1950 zlib wrapper around raw RFC 1951 DEFLATE.
 */
@:allow(digigun.compress.algorithms.ZlibRFCStreamEncoder)
class ZlibRFC implements ICompressor implements ICompressionLevelSupport implements IStreamingCompressionSupport {
  private var deflate: DeflateRFC;

  public function new(?level: Int) {
    deflate = new DeflateRFC(level);
  }

  public static function encode(data: Bytes, ?level: Int): Bytes {
    return new ZlibRFC(level).compress(data);
  }

  public static function decode(data: Bytes): Bytes {
    return new ZlibRFC().decompress(data);
  }

  public function getName(): String {
    return "zlib-rfc";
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
    return new ZlibRFCStreamEncoder(this, new DeflateRFCStreamEncoder(deflate));
  }

  public function createDecoder(): IStreamingDecoder {
    return new ZlibRFCStreamDecoder(new DeflateRFCStreamDecoder());
  }

  public function compress(data: Bytes): Bytes {
    var buffer = new BytesBuffer();
    var cmf = 0x78;
    var flg = buildFlags();
    var compressed = deflate.compress(data);
    var checksum = Adler32.make(data);

    buffer.addByte(cmf);
    buffer.addByte(flg);
    buffer.addBytes(compressed, 0, compressed.length);
    ByteFormat.writeUInt32BE(buffer, checksum);

    return buffer.getBytes();
  }

  public function decompress(data: Bytes): Bytes {
    if (data.length < 6) {
      throw "Invalid zlib stream: too short";
    }

    var cmf = data.get(0);
    var flg = data.get(1);

    if ((cmf & 0x0F) != 8) {
      throw "Invalid zlib stream: unsupported compression method";
    }
    if ((cmf >> 4) > 7) {
      throw "Invalid zlib stream: invalid window size";
    }
    if (((cmf << 8) | flg) % 31 != 0) {
      throw "Invalid zlib stream: header check failed";
    }
    if ((flg & 0x20) != 0) {
      throw "Invalid zlib stream: preset dictionary not supported";
    }

    var deflateBytes = ByteFormat.slice(data, 2, data.length - 6);
    var decompressed = deflate.decompress(deflateBytes);
    var expectedChecksum = ByteFormat.readUInt32BE(data, data.length - 4);
    var actualChecksum = Adler32.make(decompressed);

    if (actualChecksum != expectedChecksum) {
      throw "Invalid zlib stream: Adler-32 mismatch";
    }

    return decompressed;
  }

  private function buildFlags(): Int {
    var level = getCompressionLevel();
    var flevel = if (level == 0) {
      0;
    } else if (level <= 2) {
      1;
    } else if (level <= 6) {
      2;
    } else {
      3;
    };

    var flg = flevel << 6;
    var combined = 0x7800 | flg;
    flg |= 31 - (combined % 31);
    return flg & 0xFF;
  }
}
