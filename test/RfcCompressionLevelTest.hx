import digigun.compress.ICompressionLevelSupport;
import digigun.compress.algorithms.DeflateRFC;
import digigun.compress.algorithms.rfc1951.RfcBitReader;
import haxe.io.Bytes;

class RfcCompressionLevelTest {
  public static function main(): Void {
    trace("=== RFC Compression Level Test ===");

    var data = buildCompressibleData();
    var level0 = new DeflateRFC(0);
    var level1 = new DeflateRFC(1);
    var level6 = new DeflateRFC(6);
    var level9 = new DeflateRFC(9);

    assertLevelApi(level6);

    var compressed0 = level0.compress(data);
    var compressed1 = level1.compress(data);
    var compressed6 = level6.compress(data);
    var compressed9 = level9.compress(data);

    ensureRoundTrip(level0, data, compressed0);
    ensureRoundTrip(level1, data, compressed1);
    ensureRoundTrip(level6, data, compressed6);
    ensureRoundTrip(level9, data, compressed9);

    if (getFirstBlockType(compressed0) != 0) {
      throw "Compression level 0 should emit a stored block first";
    }

    if (compressed9.length > compressed0.length) {
      throw "Compression level 9 should not be larger than level 0 on compressible input";
    }

    if (compressed6.length > compressed1.length) {
      throw "Compression level 6 should not be larger than level 1 on compressible input";
    }

    trace("L0: " + compressed0.length + " bytes");
    trace("L1: " + compressed1.length + " bytes");
    trace("L6: " + compressed6.length + " bytes");
    trace("L9: " + compressed9.length + " bytes");
    trace("✓ RFC compression level tests passed");
  }

  private static function assertLevelApi(compressor: DeflateRFC): Void {
    var levelAware: ICompressionLevelSupport = compressor;
    levelAware.setCompressionLevel(4);
    if (levelAware.getCompressionLevel() != 4) {
      throw "Failed to set compression level via interface";
    }
    levelAware.setCompressionLevel(6);
  }

  private static function ensureRoundTrip(compressor: DeflateRFC, original: Bytes, compressed: Bytes): Void {
    var restored = compressor.decompress(compressed);
    if (!bytesEqual(original, restored)) {
      throw "Round-trip mismatch at level " + compressor.getCompressionLevel();
    }
  }

  private static function buildCompressibleData(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...1400) {
      buffer.add("segment:");
      buffer.add(Std.string(i % 19));
      buffer.add(":");
      buffer.add("ABCDEABCDEABCDEABCDEABCDE");
      if ((i % 23) == 0) {
        buffer.add("rare-marker-");
        buffer.add(Std.string(i));
      }
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function getFirstBlockType(data: Bytes): Int {
    var reader = new RfcBitReader(data);
    reader.readBits(1);
    return reader.readBits(2);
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
