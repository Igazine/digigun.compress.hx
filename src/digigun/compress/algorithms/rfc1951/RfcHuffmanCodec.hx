package digigun.compress.algorithms.rfc1951;

/**
 * Canonical Huffman codec compatible with RFC 1951.
 */
class RfcHuffmanCodec {
  public static inline var MAX_BITS: Int = 15;

  private var codeLengths: Array<Int>;
  private var codes: Array<Int>;
  private var decodeTable: Map<Int, Int>;
  private var maxCodeLength: Int;

  public function new(codeLengths: Array<Int>) {
    this.codeLengths = codeLengths.copy();
    this.codes = [];
    this.decodeTable = new Map();
    this.maxCodeLength = 0;
    build();
  }

  public static function createFixedLiteralLengthCodec(): RfcHuffmanCodec {
    var lengths = [];
    for (i in 0...288) {
      var length = if (i <= 143) {
        8;
      } else if (i <= 255) {
        9;
      } else if (i <= 279) {
        7;
      } else {
        8;
      };
      lengths.push(length);
    }
    return new RfcHuffmanCodec(lengths);
  }

  public static function createFixedDistanceCodec(): RfcHuffmanCodec {
    var lengths = [];
    for (i in 0...32) {
      lengths.push(5);
    }
    return new RfcHuffmanCodec(lengths);
  }

  public function getCodeLengths(): Array<Int> {
    return codeLengths.copy();
  }

  public function encodeSymbol(writer: RfcBitWriter, symbol: Int): Void {
    var length = getCodeLength(symbol);
    if (length == 0) {
      throw "Cannot encode symbol without a Huffman code: " + symbol;
    }
    writer.writeBits(codes[symbol], length);
  }

  public function decodeSymbol(reader: IRfcBitSource): Int {
    var code = 0;
    for (length in 1...(maxCodeLength + 1)) {
      code |= reader.readBits(1) << (length - 1);
      var key = makeKey(length, code);
      if (decodeTable.exists(key)) {
        return decodeTable.get(key);
      }
    }

    throw "Invalid Huffman code in DEFLATE stream";
  }

  public function getCodeLength(symbol: Int): Int {
    return symbol >= 0 && symbol < codeLengths.length ? codeLengths[symbol] : 0;
  }

  private function build(): Void {
    var blCount = [];
    for (i in 0...(MAX_BITS + 1)) {
      blCount.push(0);
    }

    for (symbol in 0...codeLengths.length) {
      var length = codeLengths[symbol];
      if (length < 0 || length > MAX_BITS) {
        throw "Invalid Huffman code length: " + length;
      }
      if (length > 0) {
        blCount[length]++;
        if (length > maxCodeLength) {
          maxCodeLength = length;
        }
      }
    }

    var nextCode = [];
    for (i in 0...(MAX_BITS + 1)) {
      nextCode.push(0);
    }

    var code = 0;
    for (bits in 1...(MAX_BITS + 1)) {
      code = (code + blCount[bits - 1]) << 1;
      nextCode[bits] = code;
    }

    var usedCodes = 0;
    for (symbol in 0...codeLengths.length) {
      var length = codeLengths[symbol];
      if (length == 0) {
        codes[symbol] = 0;
        continue;
      }

      var canonicalCode = nextCode[length];
      nextCode[length]++;
      var reversedCode = reverseBits(canonicalCode, length);
      codes[symbol] = reversedCode;
      decodeTable.set(makeKey(length, reversedCode), symbol);
      usedCodes++;
    }

    if (usedCodes == 0) {
      maxCodeLength = 0;
    }
  }

  private static function reverseBits(value: Int, count: Int): Int {
    var reversed = 0;
    for (i in 0...count) {
      reversed = (reversed << 1) | ((value >> i) & 1);
    }
    return reversed;
  }

  private static inline function makeKey(length: Int, code: Int): Int {
    return (length << 16) | code;
  }
}
