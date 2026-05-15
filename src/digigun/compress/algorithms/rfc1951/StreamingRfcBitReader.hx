package digigun.compress.algorithms.rfc1951;

import haxe.io.Bytes;

class StreamingRfcBitReader implements IRfcBitSource {
  private static inline var COMPACT_THRESHOLD: Int = 4096;

  private var data: Array<Int>;
  private var bytePos: Int;
  private var bitPos: Int;

  public function new() {
    data = [];
    bytePos = 0;
    bitPos = 0;
  }

  public function append(bytes: Bytes): Void {
    for (i in 0...bytes.length) {
      data.push(bytes.get(i));
    }
    compactIfNeeded();
  }

  public function readBits(count: Int): Int {
    if (count < 0 || count > 24) {
      throw "Unsupported bit count: " + count;
    }
    if (!hasBits(count)) {
      throw StreamingNeedMoreData.INSTANCE;
    }

    var value = 0;
    for (i in 0...count) {
      var currentByte = data[bytePos];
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
    if (!hasAlignedBytes(1)) {
      throw StreamingNeedMoreData.INSTANCE;
    }
    return data[bytePos++];
  }

  public function hasBits(count: Int): Bool {
    return availableBits() >= count;
  }

  public function hasAlignedBytes(count: Int): Bool {
    var nextBytePos = bitPos == 0 ? bytePos : bytePos + 1;
    return data.length - nextBytePos >= count;
  }

  public function availableBits(): Int {
    return (data.length - bytePos) * 8 - bitPos;
  }

  public function checkpoint(): StreamingRfcBitReaderCheckpoint {
    return {
      bytePos: bytePos,
      bitPos: bitPos
    };
  }

  public function restore(checkpoint: StreamingRfcBitReaderCheckpoint): Void {
    bytePos = checkpoint.bytePos;
    bitPos = checkpoint.bitPos;
  }

  public function isByteAligned(): Bool {
    return bitPos == 0;
  }

  public function getConsumedByteLength(): Int {
    return bytePos + (bitPos > 0 ? 1 : 0);
  }

  public function getUnreadBytes(): Bytes {
    var start = getConsumedByteLength();
    var result = Bytes.alloc(data.length - start);
    for (i in start...data.length) {
      result.set(i - start, data[i]);
    }
    return result;
  }

  public function compactIfNeeded(): Void {
    if (bytePos < COMPACT_THRESHOLD) {
      return;
    }

    var consumed = bytePos;
    if (consumed <= 0) {
      return;
    }

    data.splice(0, consumed);
    bytePos = 0;
  }
}

typedef StreamingRfcBitReaderCheckpoint = {
  var bytePos: Int;
  var bitPos: Int;
}

class StreamingNeedMoreData {
  public static var INSTANCE = new StreamingNeedMoreData();

  public function new() {
  }
}
