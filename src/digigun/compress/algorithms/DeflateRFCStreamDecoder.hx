package digigun.compress.algorithms;

import digigun.compress.IStreamingDecoder;
import digigun.compress.algorithms.rfc1951.RfcHuffmanCodec;
import digigun.compress.algorithms.rfc1951.StreamingRfcBitReader;
import digigun.compress.algorithms.rfc1951.StreamingRfcBitReader.StreamingNeedMoreData;
import digigun.compress.utils.ByteFormat;
import haxe.io.Bytes;

class DeflateRFCStreamDecoder implements IStreamingDecoder {
  private static inline var STATE_BLOCK_HEADER: Int = 0;
  private static inline var STATE_STORED_HEADER: Int = 1;
  private static inline var STATE_STORED_DATA: Int = 2;
  private static inline var STATE_DYNAMIC_HEADER: Int = 3;
  private static inline var STATE_COMPRESSED_DATA: Int = 4;
  private static inline var STATE_DONE: Int = 5;

  private var reader: StreamingRfcBitReader;
  private var history: DeflateHistoryWindow;
  private var state: Int;
  private var currentBlockIsFinal: Bool;
  private var storedRemaining: Int;
  private var literalCodec: Null<RfcHuffmanCodec>;
  private var distanceCodec: Null<RfcHuffmanCodec>;

  public function new() {
    reader = new StreamingRfcBitReader();
    history = new DeflateHistoryWindow();
    state = STATE_BLOCK_HEADER;
    currentBlockIsFinal = false;
    storedRemaining = 0;
    literalCodec = null;
    distanceCodec = null;
  }

  public function write(data: Bytes): Bytes {
    if (isFinished()) {
      throw "Streaming DEFLATE decoder already finished";
    }

    if (data.length > 0) {
      reader.append(data);
    }

    return processAvailable(false);
  }

  public function finish(): Bytes {
    var output = processAvailable(true);
    if (!isFinished()) {
      throw "Unexpected end of DEFLATE stream";
    }
    return output;
  }

  public function isFinished(): Bool {
    return state == STATE_DONE;
  }

  public function getUnreadInput(): Bytes {
    return reader.getUnreadBytes();
  }

  private function processAvailable(atEnd: Bool): Bytes {
    var output = [];

    while (true) {
      var progress = false;

      switch (state) {
        case STATE_BLOCK_HEADER:
          progress = tryReadBlockHeader();
        case STATE_STORED_HEADER:
          progress = tryReadStoredHeader();
        case STATE_STORED_DATA:
          progress = tryReadStoredData(output);
        case STATE_DYNAMIC_HEADER:
          progress = tryReadDynamicHeader();
        case STATE_COMPRESSED_DATA:
          progress = tryReadCompressedData(output);
        case STATE_DONE:
          break;
      }

      if (state == STATE_DONE || !progress) {
        break;
      }
    }

    if (atEnd && !isFinished() && reader.availableBits() > 0) {
      throw "Unexpected end of DEFLATE stream";
    }

    reader.compactIfNeeded();
    return toBytes(output);
  }

  private function tryReadBlockHeader(): Bool {
    var checkpoint = reader.checkpoint();
    try {
      currentBlockIsFinal = reader.readBits(1) == 1;
      var blockType = reader.readBits(2);
      switch (blockType) {
        case 0:
          state = STATE_STORED_HEADER;
        case 1:
          literalCodec = DeflateRFC.getFixedLiteralCodec();
          distanceCodec = DeflateRFC.getFixedDistanceCodec();
          state = STATE_COMPRESSED_DATA;
        case 2:
          state = STATE_DYNAMIC_HEADER;
        case 3:
          throw "Reserved DEFLATE block type";
      }
      return true;
    } catch (_: StreamingNeedMoreData) {
      reader.restore(checkpoint);
      return false;
    }
  }

  private function tryReadStoredHeader(): Bool {
    var checkpoint = reader.checkpoint();
    try {
      reader.alignToByte();
      var len = reader.readAlignedByte() | (reader.readAlignedByte() << 8);
      var nlen = reader.readAlignedByte() | (reader.readAlignedByte() << 8);
      if ((len ^ nlen) != 0xFFFF) {
        throw "Invalid stored block length";
      }
      storedRemaining = len;
      state = STATE_STORED_DATA;
      return true;
    } catch (_: StreamingNeedMoreData) {
      reader.restore(checkpoint);
      return false;
    }
  }

  private function tryReadStoredData(output: Array<Int>): Bool {
    var readAny = false;
    while (storedRemaining > 0) {
      var checkpoint = reader.checkpoint();
      try {
        emitByte(reader.readAlignedByte(), output);
        storedRemaining--;
        readAny = true;
      } catch (_: StreamingNeedMoreData) {
        reader.restore(checkpoint);
        return readAny;
      }
    }

    completeBlock();
    return true;
  }

  private function tryReadDynamicHeader(): Bool {
    var checkpoint = reader.checkpoint();
    try {
      var hlit = reader.readBits(5) + 257;
      var hdist = reader.readBits(5) + 1;
      var hclen = reader.readBits(4) + 4;

      var codeLengthCodeLengths = [];
      for (i in 0...19) {
        codeLengthCodeLengths.push(0);
      }

      for (i in 0...hclen) {
        codeLengthCodeLengths[DeflateRFC.getCodeLengthOrder()[i]] = reader.readBits(3);
      }

      var codeLengthCodec = new RfcHuffmanCodec(codeLengthCodeLengths);
      var combinedLengths = DeflateRFC.decodeCodeLengths(reader, codeLengthCodec, hlit + hdist);

      var literalLengths = [];
      for (i in 0...hlit) {
        literalLengths.push(combinedLengths[i]);
      }

      var distanceLengths = [];
      for (i in 0...hdist) {
        distanceLengths.push(combinedLengths[hlit + i]);
      }

      literalCodec = new RfcHuffmanCodec(literalLengths);
      distanceCodec = new RfcHuffmanCodec(DeflateRFC.normalizeDistanceLengths(distanceLengths));
      state = STATE_COMPRESSED_DATA;
      return true;
    } catch (_: StreamingNeedMoreData) {
      reader.restore(checkpoint);
      return false;
    }
  }

  private function tryReadCompressedData(output: Array<Int>): Bool {
    var produced = false;

    while (true) {
      var checkpoint = reader.checkpoint();
      try {
        var symbol = literalCodec.decodeSymbol(reader);
        if (symbol < 256) {
          emitByte(symbol, output);
          produced = true;
          continue;
        }
        if (symbol == 256) {
          completeBlock();
          return true;
        }

        var length = DeflateRFC.decodeLengthValue(reader, symbol);
        var distanceSymbol = distanceCodec.decodeSymbol(reader);
        var distance = DeflateRFC.decodeDistanceValue(reader, distanceSymbol);
        history.copy(distance, length, output);
        produced = true;
      } catch (_: StreamingNeedMoreData) {
        reader.restore(checkpoint);
        return produced;
      }
    }
    return produced;
  }

  private function emitByte(value: Int, output: Array<Int>): Void {
    history.append(value);
    output.push(value & 0xFF);
  }

  private function completeBlock(): Void {
    literalCodec = null;
    distanceCodec = null;
    reader.compactIfNeeded();
    if (currentBlockIsFinal) {
      state = STATE_DONE;
    } else {
      state = STATE_BLOCK_HEADER;
    }
  }

  private static function toBytes(values: Array<Int>): Bytes {
    return ByteFormat.fromArray(values);
  }
}

private class DeflateHistoryWindow {
  private var values: Array<Int>;
  private var writePos: Int;
  private var length: Int;

  public function new() {
    values = [];
    for (_ in 0...32768) {
      values.push(0);
    }
    writePos = 0;
    length = 0;
  }

  public function append(value: Int): Void {
    values[writePos] = value & 0xFF;
    writePos = (writePos + 1) & 0x7FFF;
    if (length < 32768) {
      length++;
    }
  }

  public function copy(distance: Int, count: Int, output: Array<Int>): Void {
    if (distance <= 0 || distance > length) {
      throw "Invalid match distance: " + distance;
    }

    for (_ in 0...count) {
      var value = getDistanceByte(distance);
      append(value);
      output.push(value);
    }
  }

  private function getDistanceByte(distance: Int): Int {
    var index = writePos - distance;
    if (index < 0) {
      index += 32768;
    }
    return values[index];
  }
}
