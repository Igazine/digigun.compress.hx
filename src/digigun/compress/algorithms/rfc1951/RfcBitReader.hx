package digigun.compress.algorithms.rfc1951;

import haxe.io.Bytes;

/**
 * Bit reader for RFC 1951 DEFLATE streams.
 * Bits are consumed least-significant-bit first.
 */
class RfcBitReader implements IRfcBitSource {
  private var data: Bytes;
  private var bytePos: Int = 0;
  private var bitPos: Int = 0;

  public function new(data: Bytes) {
    this.data = data;
  }

  public function readBits(count: Int): Int {
    if (count < 0 || count > 24) {
      throw "Unsupported bit count: " + count;
    }

    var value = 0;
    for (i in 0...count) {
      if (bytePos >= data.length) {
        throw "Unexpected end of DEFLATE stream";
      }

      var currentByte = data.get(bytePos);
      var bit = (currentByte >> bitPos) & 1;
      value |= bit << i;

      bitPos++;
      if (bitPos == 8) {
        bitPos = 0;
        bytePos++;
      }
    }

    return value;
  }

  public function alignToByte(): Void {
    if (bitPos != 0) {
      bitPos = 0;
      bytePos++;
    }
  }

  public function readAlignedByte(): Int {
    alignToByte();
    if (bytePos >= data.length) {
      throw "Unexpected end of DEFLATE stream";
    }
    return data.get(bytePos++);
  }

  public function getBitPosition(): Int {
    return bytePos * 8 + bitPos;
  }
}
