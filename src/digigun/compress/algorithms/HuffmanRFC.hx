package digigun.compress.algorithms;

import digigun.compress.algorithms.rfc1951.RfcHuffmanCodec;

/**
 * Public RFC 1951 canonical Huffman helper.
 * This is a DEFLATE building block, not a standalone interchange format.
 */
class HuffmanRFC {
  public static function fromCodeLengths(codeLengths: Array<Int>): RfcHuffmanCodec {
    return new RfcHuffmanCodec(codeLengths);
  }

  public static function createFixedLiteralLengthCodec(): RfcHuffmanCodec {
    return RfcHuffmanCodec.createFixedLiteralLengthCodec();
  }

  public static function createFixedDistanceCodec(): RfcHuffmanCodec {
    return RfcHuffmanCodec.createFixedDistanceCodec();
  }
}
