package digigun.compress.algorithms;

import digigun.compress.ICompressor;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.Int64;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * Pure-Haxe decoder for the legacy `.lzma` / LZMA-Alone container.
 *
 * The current implementation focuses on decompression first so it remains
 * cross-target and specification-correct without introducing a partial
 * encoder. Compression will be added separately.
 */
class LzmaAlone implements ICompressor {
  public function new() {}

  public static function decode(data: Bytes): Bytes {
    return new LzmaAlone().decompress(data);
  }

  public function getName(): String {
    return "lzma-alone";
  }

  public function supportsStreaming(): Bool {
    return false;
  }

  public function createEncoder(): Null<IStreamingEncoder> {
    return null;
  }

  public function createDecoder(): Null<IStreamingDecoder> {
    return null;
  }

  public function compress(data: Bytes): Bytes {
    throw "LZMA compression is not implemented yet";
  }

  public function decompress(data: Bytes): Bytes {
    if (data.length < 13) {
      throw "Invalid LZMA stream: too short";
    }

    var props = data.get(0);
    if (props >= 9 * 5 * 5) {
      throw "Invalid LZMA stream: unsupported properties";
    }

    var lc = props % 9;
    var remainder = Std.int(props / 9);
    var lp = remainder % 5;
    var pb = Std.int(remainder / 5);

    var dictionarySize = ByteFormat.readUInt32LE(data, 1);
    if (dictionarySize < 0) {
      throw "Invalid LZMA stream: dictionary size out of range";
    }
    if (dictionarySize == 0) {
      dictionarySize = 1;
    }

    var unpackedSize = ByteFormat.readUInt64LE(data, 5);
    var hasKnownSize = !isUnknownUnpackedSize(unpackedSize);
    if (hasKnownSize && unpackedSize.high != 0) {
      throw "Invalid LZMA stream: output size exceeds current implementation limit";
    }

    var compressedOffset = 13;
    var compressedLength = data.length - compressedOffset;
    var compressed = ByteFormat.slice(data, compressedOffset, compressedLength);

    var decoder = new LzmaDecoder(lc, lp, pb, dictionarySize);
    return decoder.decode(compressed, hasKnownSize ? unpackedSize.low : -1, hasKnownSize);
  }

  private static function isUnknownUnpackedSize(value: Int64): Bool {
    return value.high == -1 && value.low == -1;
  }
}

private class LzmaDecoder {
  public static inline var NUM_STATES: Int = 12;
  public static inline var NUM_POS_SLOT_BITS: Int = 6;
  public static inline var NUM_LEN_TO_POS_STATES: Int = 4;
  public static inline var MATCH_MIN_LEN: Int = 2;
  public static inline var NUM_ALIGN_BITS: Int = 4;
  public static inline var START_POS_MODEL_INDEX: Int = 4;
  public static inline var END_POS_MODEL_INDEX: Int = 14;
  public static inline var NUM_FULL_DISTANCES: Int = 1 << (END_POS_MODEL_INDEX >> 1);
  public static inline var NUM_POS_STATES_BITS_MAX: Int = 4;
  public static inline var NUM_LOW_LEN_SYMBOLS: Int = 1 << 3;
  public static inline var NUM_MID_LEN_SYMBOLS: Int = 1 << 3;
  public static inline var NUM_LIT_STATES: Int = 7;

  private var posStateMask: Int;
  private var isMatch: Array<Int>;
  private var isRep: Array<Int>;
  private var isRepG0: Array<Int>;
  private var isRepG1: Array<Int>;
  private var isRepG2: Array<Int>;
  private var isRep0Long: Array<Int>;
  private var posSlotDecoder: Array<LzmaBitTreeDecoder>;
  private var posDecoders: Array<Int>;
  private var posAlignDecoder: LzmaBitTreeDecoder;
  private var lenDecoder: LzmaLenDecoder;
  private var repLenDecoder: LzmaLenDecoder;
  private var literalDecoder: LzmaLiteralDecoder;
  private var outWindow: LzmaOutWindow;
  private var rangeDecoder: LzmaRangeDecoder;
  private var dictionarySizeCheck: Int;

  public function new(lc: Int, lp: Int, pb: Int, dictionarySize: Int) {
    if (lc > 8 || lp > 4 || pb > 4) {
      throw "Invalid LZMA stream: unsupported lc/lp/pb";
    }

    posStateMask = (1 << pb) - 1;
    isMatch = LzmaProb.initModels(NUM_STATES << NUM_POS_STATES_BITS_MAX);
    isRep = LzmaProb.initModels(NUM_STATES);
    isRepG0 = LzmaProb.initModels(NUM_STATES);
    isRepG1 = LzmaProb.initModels(NUM_STATES);
    isRepG2 = LzmaProb.initModels(NUM_STATES);
    isRep0Long = LzmaProb.initModels(NUM_STATES << NUM_POS_STATES_BITS_MAX);
    posSlotDecoder = [];
    for (_ in 0...NUM_LEN_TO_POS_STATES) {
      posSlotDecoder.push(new LzmaBitTreeDecoder(NUM_POS_SLOT_BITS));
    }
    posDecoders = LzmaProb.initModels(NUM_FULL_DISTANCES - END_POS_MODEL_INDEX);
    posAlignDecoder = new LzmaBitTreeDecoder(NUM_ALIGN_BITS);
    lenDecoder = new LzmaLenDecoder(pb);
    repLenDecoder = new LzmaLenDecoder(pb);
    literalDecoder = new LzmaLiteralDecoder(lp, lc);
    outWindow = new LzmaOutWindow(dictionarySize);
    rangeDecoder = new LzmaRangeDecoder();
    dictionarySizeCheck = dictionarySize;
  }

  public function decode(data: Bytes, unpackedSize: Int, hasKnownSize: Bool): Bytes {
    rangeDecoder.init(data);
    reset();

    var state = 0;
    var rep0 = 0;
    var rep1 = 0;
    var rep2 = 0;
    var rep3 = 0;
    var nowPos = 0;
    var prevByte = 0;
    var sawEndMarker = false;

    while (!hasKnownSize || nowPos < unpackedSize) {
      var posState = nowPos & posStateMask;

      if (rangeDecoder.decodeBit(isMatch, (state << NUM_POS_STATES_BITS_MAX) + posState) == 0) {
        var literalCoder = literalDecoder.getDecoder(nowPos, prevByte);
        if (state < NUM_LIT_STATES) {
          prevByte = literalCoder.decodeNormal(rangeDecoder);
        } else {
          prevByte = literalCoder.decodeWithMatchByte(rangeDecoder, outWindow.getByte(rep0));
        }

        outWindow.putByte(prevByte);
        state = stateUpdateChar(state);
        nowPos++;
        continue;
      }

      var len = 0;
      if (rangeDecoder.decodeBit(isRep, state) == 1) {
        if (rangeDecoder.decodeBit(isRepG0, state) == 0) {
          if (rangeDecoder.decodeBit(isRep0Long, (state << NUM_POS_STATES_BITS_MAX) + posState) == 0) {
            state = state < NUM_LIT_STATES ? 9 : 11;
            prevByte = outWindow.getByte(rep0);
            outWindow.putByte(prevByte);
            nowPos++;
            continue;
          }
        } else {
          var distance: Int;
          if (rangeDecoder.decodeBit(isRepG1, state) == 0) {
            distance = rep1;
          } else {
            if (rangeDecoder.decodeBit(isRepG2, state) == 0) {
              distance = rep2;
            } else {
              distance = rep3;
              rep3 = rep2;
            }
            rep2 = rep1;
          }
          rep1 = rep0;
          rep0 = distance;
        }

        len = repLenDecoder.decode(rangeDecoder, posState) + MATCH_MIN_LEN;
        state = state < NUM_LIT_STATES ? 8 : 11;
      } else {
        rep3 = rep2;
        rep2 = rep1;
        rep1 = rep0;

        len = lenDecoder.decode(rangeDecoder, posState) + MATCH_MIN_LEN;
        state = state < NUM_LIT_STATES ? 7 : 10;

        var posSlot = posSlotDecoder[getLenToPosState(len)].decode(rangeDecoder);
        if (posSlot >= START_POS_MODEL_INDEX) {
          var numDirectBits = (posSlot >> 1) - 1;
          rep0 = (2 | (posSlot & 1)) << numDirectBits;

          if (posSlot < END_POS_MODEL_INDEX) {
            rep0 += LzmaBitTreeDecoder.reverseDecodeModels(posDecoders, rep0 - posSlot - 1, rangeDecoder, numDirectBits);
          } else {
            rep0 += rangeDecoder.decodeDirectBits(numDirectBits - NUM_ALIGN_BITS) << NUM_ALIGN_BITS;
            rep0 += posAlignDecoder.decodeReverse(rangeDecoder);
            if (rep0 < 0) {
              if (rep0 == -1) {
                sawEndMarker = true;
                break;
              }
              throw "Invalid LZMA stream: invalid distance";
            }
          }
        } else {
          rep0 = posSlot;
        }
      }

      if (rep0 >= nowPos || rep0 >= dictionarySizeCheck) {
        throw "Invalid LZMA stream: distance out of range";
      }

      outWindow.copyMatch(rep0, len);
      nowPos += len;
      prevByte = outWindow.getByte(0);
    }

    if (hasKnownSize && outWindow.length() != unpackedSize) {
      throw "Invalid LZMA stream: size mismatch";
    }
    if (!hasKnownSize) {
      if (!sawEndMarker) {
        throw "Invalid LZMA stream: missing end marker";
      }
      if (rangeDecoder.getPosition() != data.length) {
        throw "Invalid LZMA stream: trailing bytes after end marker";
      }
    }

    return outWindow.toBytes();
  }

  private function reset(): Void {
    LzmaProb.resetModels(isMatch);
    LzmaProb.resetModels(isRep);
    LzmaProb.resetModels(isRepG0);
    LzmaProb.resetModels(isRepG1);
    LzmaProb.resetModels(isRepG2);
    LzmaProb.resetModels(isRep0Long);
    LzmaProb.resetModels(posDecoders);
    for (decoder in posSlotDecoder) {
      decoder.reset();
    }
    posAlignDecoder.reset();
    lenDecoder.reset();
    repLenDecoder.reset();
    literalDecoder.reset();
    outWindow.reset();
  }

  private static inline function getLenToPosState(len: Int): Int {
    len -= MATCH_MIN_LEN;
    return len < NUM_LEN_TO_POS_STATES ? len : NUM_LEN_TO_POS_STATES - 1;
  }

  private static inline function stateUpdateChar(state: Int): Int {
    if (state < 4) {
      return 0;
    }
    if (state < 10) {
      return state - 3;
    }
    return state - 6;
  }
}

private class LzmaProb {
  public static inline var BIT_MODEL_TOTAL_BITS: Int = 11;
  public static inline var BIT_MODEL_TOTAL: Int = 1 << BIT_MODEL_TOTAL_BITS;
  public static inline var MOVE_BITS: Int = 5;

  public static function initModels(length: Int): Array<Int> {
    var values = [];
    for (_ in 0...length) {
      values.push(BIT_MODEL_TOTAL >> 1);
    }
    return values;
  }

  public static function resetModels(models: Array<Int>): Void {
    for (i in 0...models.length) {
      models[i] = BIT_MODEL_TOTAL >> 1;
    }
  }
}

private class LzmaRangeDecoder {
  private static inline var TOP_MASK: Int = 0xFF000000;
  private static inline var TOP_VALUE: Int = 1 << 24;

  private var data: Bytes;
  private var position: Int;
  private var code: Int;
  private var range: Int;

  public function new() {}

  public function init(data: Bytes): Void {
    if (data.length < 5) {
      throw "Invalid LZMA stream: truncated range coder state";
    }
    this.data = data;
    position = 0;
    if (readByte() != 0) {
      throw "Invalid LZMA stream: bad range coder marker";
    }
    code = 0;
    range = -1;
    for (_ in 0...4) {
      code = (code << 8) | readByte();
    }
  }

  public function decodeBit(probs: Array<Int>, index: Int): Int {
    var prob = probs[index];
    var bound = (range >>> LzmaProb.BIT_MODEL_TOTAL_BITS) * prob;

    if ((code ^ 0x80000000) < (bound ^ 0x80000000)) {
      range = bound;
      probs[index] = prob + ((LzmaProb.BIT_MODEL_TOTAL - prob) >>> LzmaProb.MOVE_BITS);
      if ((range & TOP_MASK) == 0) {
        code = (code << 8) | readByte();
        range <<= 8;
      }
      return 0;
    }

    range -= bound;
    code -= bound;
    probs[index] = prob - (prob >>> LzmaProb.MOVE_BITS);
    if ((range & TOP_MASK) == 0) {
      code = (code << 8) | readByte();
      range <<= 8;
    }
    return 1;
  }

  public function decodeDirectBits(numBits: Int): Int {
    var result = 0;
    for (_ in 0...numBits) {
      range >>>= 1;
      var t = (code - range) >>> 31;
      code -= range & (t - 1);
      result = (result << 1) | (1 - t);
      if ((range & TOP_MASK) == 0) {
        code = (code << 8) | readByte();
        range <<= 8;
      }
    }
    return result;
  }

  private function readByte(): Int {
    if (position >= data.length) {
      throw "Invalid LZMA stream: truncated input";
    }
    return data.get(position++);
  }

  public function getPosition(): Int {
    return position;
  }
}

private class LzmaBitTreeDecoder {
  public var models: Array<Int>;
  private var numBits: Int;

  public function new(numBits: Int) {
    this.numBits = numBits;
    models = LzmaProb.initModels(1 << numBits);
  }

  public function reset(): Void {
    LzmaProb.resetModels(models);
  }

  public function decode(rangeDecoder: LzmaRangeDecoder): Int {
    var symbol = 1;
    for (_ in 0...numBits) {
      symbol = (symbol << 1) | rangeDecoder.decodeBit(models, symbol);
    }
    return symbol - (1 << numBits);
  }

  public function decodeReverse(rangeDecoder: LzmaRangeDecoder): Int {
    return reverseDecodeModels(models, 0, rangeDecoder, numBits);
  }

  public static function reverseDecodeModels(models: Array<Int>, startIndex: Int, rangeDecoder: LzmaRangeDecoder, numBits: Int): Int {
    var symbol = 1;
    var result = 0;
    for (bitIndex in 0...numBits) {
      var bit = rangeDecoder.decodeBit(models, startIndex + symbol);
      symbol = (symbol << 1) | bit;
      result |= bit << bitIndex;
    }
    return result;
  }
}

private class LzmaLenDecoder {
  private static inline var NUM_POS_STATES_MAX: Int = 16;

  private var choice: Array<Int>;
  private var lowCoder: Array<LzmaBitTreeDecoder>;
  private var midCoder: Array<LzmaBitTreeDecoder>;
  private var highCoder: LzmaBitTreeDecoder;
  private var numPosStates: Int;

  public function new(numPosStateBits: Int) {
    numPosStates = 1 << numPosStateBits;
    choice = LzmaProb.initModels(2);
    lowCoder = [];
    midCoder = [];
    for (_ in 0...NUM_POS_STATES_MAX) {
      lowCoder.push(new LzmaBitTreeDecoder(3));
      midCoder.push(new LzmaBitTreeDecoder(3));
    }
    highCoder = new LzmaBitTreeDecoder(8);
  }

  public function reset(): Void {
    LzmaProb.resetModels(choice);
    for (i in 0...numPosStates) {
      lowCoder[i].reset();
      midCoder[i].reset();
    }
    highCoder.reset();
  }

  public function decode(rangeDecoder: LzmaRangeDecoder, posState: Int): Int {
    if (rangeDecoder.decodeBit(choice, 0) == 0) {
      return lowCoder[posState].decode(rangeDecoder);
    }
    var symbol = LzmaDecoder.NUM_LOW_LEN_SYMBOLS;
    if (rangeDecoder.decodeBit(choice, 1) == 0) {
      return symbol + midCoder[posState].decode(rangeDecoder);
    }
    return symbol + LzmaDecoder.NUM_MID_LEN_SYMBOLS + highCoder.decode(rangeDecoder);
  }
}

private class LzmaLiteralDecoder {
  private var coders: Array<LzmaDecoder2>;
  private var numPrevBits: Int;
  private var posMask: Int;

  public function new(numPosBits: Int, numPrevBits: Int) {
    this.numPrevBits = numPrevBits;
    posMask = (1 << numPosBits) - 1;
    coders = [];
    var count = 1 << (numPosBits + numPrevBits);
    for (_ in 0...count) {
      coders.push(new LzmaDecoder2());
    }
  }

  public function reset(): Void {
    for (coder in coders) {
      coder.reset();
    }
  }

  public function getDecoder(pos: Int, prevByte: Int): LzmaDecoder2 {
    return coders[((pos & posMask) << numPrevBits) + (prevByte >>> (8 - numPrevBits))];
  }
}

private class LzmaDecoder2 {
  private var decoders: Array<Int>;

  public function new() {
    decoders = LzmaProb.initModels(0x300);
  }

  public function reset(): Void {
    LzmaProb.resetModels(decoders);
  }

  public function decodeNormal(rangeDecoder: LzmaRangeDecoder): Int {
    var symbol = 1;
    while (symbol < 0x100) {
      symbol = (symbol << 1) | rangeDecoder.decodeBit(decoders, symbol);
    }
    return symbol & 0xFF;
  }

  public function decodeWithMatchByte(rangeDecoder: LzmaRangeDecoder, matchByte: Int): Int {
    var symbol = 1;
    var currentMatchByte = matchByte;

    while (symbol < 0x100) {
      var matchBit = (currentMatchByte >> 7) & 1;
      currentMatchByte = (currentMatchByte << 1) & 0xFF;
      var bit = rangeDecoder.decodeBit(decoders, ((1 + matchBit) << 8) + symbol);
      symbol = (symbol << 1) | bit;
      if (matchBit != bit) {
        while (symbol < 0x100) {
          symbol = (symbol << 1) | rangeDecoder.decodeBit(decoders, symbol);
        }
        break;
      }
    }

    return symbol & 0xFF;
  }
}

private class LzmaOutWindow {
  private var buffer: Bytes;
  private var windowSize: Int;
  private var pos: Int;
  private var total: Int;
  private var output: BytesBuffer;

  public function new(windowSize: Int) {
    this.windowSize = windowSize > 0 ? windowSize : 1;
    buffer = Bytes.alloc(this.windowSize);
    output = new BytesBuffer();
    reset();
  }

  public function reset(): Void {
    pos = 0;
    total = 0;
  }

  public function putByte(value: Int): Void {
    buffer.set(pos, value & 0xFF);
    pos++;
    if (pos >= windowSize) {
      pos = 0;
    }
    total++;
    output.addByte(value & 0xFF);
  }

  public function getByte(distance: Int): Int {
    var readPos = pos - distance - 1;
    if (readPos < 0) {
      readPos += windowSize;
    }
    return buffer.get(readPos);
  }

  public function copyMatch(distance: Int, length: Int): Void {
    for (_ in 0...length) {
      putByte(getByte(distance));
    }
  }

  public function length(): Int {
    return total;
  }

  public function toBytes(): Bytes {
    return output.getBytes();
  }
}
