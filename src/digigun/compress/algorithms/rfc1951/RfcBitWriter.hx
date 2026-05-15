package digigun.compress.algorithms.rfc1951;

import haxe.io.Bytes;

/**
 * Bit writer for RFC 1951 DEFLATE streams.
 * Bits are written least-significant-bit first.
 */
class RfcBitWriter {
  private var bytes: Array<Int>;
  private var currentByte: Int = 0;
  private var bitPos: Int = 0;

  public function new() {
    bytes = [];
  }

  public function writeBits(value: Int, count: Int): Void {
    if (count < 0 || count > 24) {
      throw "Unsupported bit count: " + count;
    }

    for (i in 0...count) {
      var bit = (value >> i) & 1;
      currentByte |= bit << bitPos;
      bitPos++;

      if (bitPos == 8) {
        flushCurrentByte();
      }
    }
  }

  public function alignToByte(): Void {
    if (bitPos > 0) {
      flushCurrentByte();
    }
  }

  public function writeAlignedByte(value: Int): Void {
    alignToByte();
    bytes.push(value & 0xFF);
  }

  public function getCommittedBytes(): Bytes {
    return toBytes(bytes);
  }

  public function getBytes(): Bytes {
    alignToByte();
    return toBytes(bytes);
  }

  private function flushCurrentByte(): Void {
    bytes.push(currentByte & 0xFF);
    currentByte = 0;
    bitPos = 0;
  }

  private static function toBytes(values: Array<Int>): Bytes {
    var result = Bytes.alloc(values.length);
    for (i in 0...values.length) {
      result.set(i, values[i] & 0xFF);
    }
    return result;
  }
}
