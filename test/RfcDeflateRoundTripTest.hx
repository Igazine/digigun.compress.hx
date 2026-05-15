import digigun.compress.algorithms.DeflateRFC;
import digigun.compress.algorithms.rfc1951.RfcBitReader;
import digigun.compress.algorithms.rfc1951.RfcHuffmanCodec;
import haxe.io.Bytes;

class RfcDeflateRoundTripTest {
  public static function main(): Void {
    trace("=== RFC DEFLATE Round-Trip Test ===");
    var compressor = new DeflateRFC();

    var cases = [
      { name: "empty", data: Bytes.alloc(0) },
      { name: "short-literal", data: Bytes.ofString("hello") },
      { name: "english-text", data: Bytes.ofString("The quick brown fox jumps over the lazy dog.") },
      { name: "single-char-run", data: Bytes.ofString("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") },
      { name: "repeated-pattern", data: Bytes.ofString("abcabcabcabcabcabcabcabcabcabcabcabc") },
      { name: "binary", data: buildBinaryCase() },
      { name: "incompressible", data: buildIncompressibleCase() },
      { name: "skewed-literals", data: buildSkewedLiteralCase() }
    ];

    var sawDynamicBlock = false;
    var sawStoredBlock = false;

    for (testCase in cases) {
      var compressed = compressor.compress(testCase.data);
      var decompressed = compressor.decompress(compressed);
      var blockType = getFirstBlockType(compressed);
      trace(testCase.name + " -> block type " + blockType + ", compressed bytes " + compressed.length);

      if (blockType == 2) {
        sawDynamicBlock = true;
      } else if (blockType == 0) {
        sawStoredBlock = true;
      }

      if (!bytesEqual(testCase.data, decompressed)) {
        throw "Round-trip mismatch for input length " + testCase.data.length;
      }
    }

    if (!sawDynamicBlock) {
      throw "Expected at least one test case to use a dynamic-Huffman block";
    }

    if (!sawStoredBlock) {
      throw "Expected at least one test case to use a stored block";
    }

    testMultiBlockOutput(compressor);
    testTrailingBytesRejected(compressor);

    trace("✓ RFC DEFLATE round-trip tests passed");
  }

  private static function buildBinaryCase(): Bytes {
    var bytes = Bytes.alloc(1024);
    for (i in 0...bytes.length) {
      bytes.set(i, (i * 31 + 17) & 0xFF);
    }
    return bytes;
  }

  private static function buildIncompressibleCase(): Bytes {
    var bytes = Bytes.alloc(2048);
    var state = 0x13579BDF;
    for (i in 0...bytes.length) {
      state ^= state << 13;
      state ^= state >>> 17;
      state ^= state << 5;
      bytes.set(i, state & 0xFF);
    }
    return bytes;
  }

  private static function buildSkewedLiteralCase(): Bytes {
    var chars = ["A", "B", "C", "D", "E"];
    var buffer = new StringBuf();
    for (i in 0...4000) {
      buffer.add(chars[(i * 7 + (i >> 3)) % chars.length]);
      if ((i % 97) == 0) {
        buffer.add("Q");
      }
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function buildLargeMultiBlockCase(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...1300) {
      buffer.add("segment:");
      buffer.add(Std.string(i % 37));
      buffer.add(":");
      buffer.add("ABCDEABCDEABCDEABCDE");
      if ((i % 11) == 0) {
        buffer.add("rare-marker-" + Std.string(i) + "-");
      }
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function testMultiBlockOutput(compressor: DeflateRFC): Void {
    var input = buildLargeMultiBlockCase();
    var compressed = compressor.compress(input);
    var decompressed = compressor.decompress(compressed);
    var blockCount = countBlocks(compressed);

    trace("multi-block -> blocks " + blockCount + ", compressed bytes " + compressed.length);

    if (!bytesEqual(input, decompressed)) {
      throw "Multi-block round-trip mismatch";
    }

    if (blockCount < 2) {
      throw "Expected a multi-block DEFLATE stream";
    }
  }

  private static function testTrailingBytesRejected(compressor: DeflateRFC): Void {
    var compressed = compressor.compress(Bytes.ofString("trailing-check"));
    var withTrailing = concatBytes(compressed, Bytes.ofHex("AABBCC"));
    var thrown = false;

    try {
      compressor.decompress(withTrailing);
    } catch (_: Dynamic) {
      thrown = true;
    }

    if (!thrown) {
      throw "Expected trailing bytes after DEFLATE stream to be rejected";
    }
  }

  private static function getFirstBlockType(data: Bytes): Int {
    if (data.length == 0) {
      throw "Compressed stream must not be empty";
    }
    return (data.get(0) >> 1) & 0x03;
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

  private static function countBlocks(data: Bytes): Int {
    var reader = new RfcBitReader(data);
    var fixedLiteralCodec = RfcHuffmanCodec.createFixedLiteralLengthCodec();
    var fixedDistanceCodec = RfcHuffmanCodec.createFixedDistanceCodec();
    var count = 0;
    var isFinal = false;

    while (!isFinal) {
      isFinal = reader.readBits(1) == 1;
      var blockType = reader.readBits(2);
      count++;

      switch (blockType) {
        case 0:
          reader.alignToByte();
          var len = reader.readAlignedByte() | (reader.readAlignedByte() << 8);
          var nlen = reader.readAlignedByte() | (reader.readAlignedByte() << 8);
          if ((len ^ nlen) != 0xFFFF) {
            throw "Invalid stored block while counting";
          }
          for (i in 0...len) {
            reader.readAlignedByte();
          }
        case 1:
          skipCompressedBlock(reader, fixedLiteralCodec, fixedDistanceCodec);
        case 2:
          skipDynamicBlock(reader);
        case 3:
          throw "Reserved DEFLATE block type";
      }
    }

    return count;
  }

  private static function skipDynamicBlock(reader: RfcBitReader): Void {
    var hlit = reader.readBits(5) + 257;
    var hdist = reader.readBits(5) + 1;
    var hclen = reader.readBits(4) + 4;
    var order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
    var codeLengthCodeLengths = [];

    for (i in 0...19) {
      codeLengthCodeLengths.push(0);
    }

    for (i in 0...hclen) {
      codeLengthCodeLengths[order[i]] = reader.readBits(3);
    }

    var codeLengthCodec = new RfcHuffmanCodec(codeLengthCodeLengths);
    var combinedLengths = [];

    while (combinedLengths.length < hlit + hdist) {
      var symbol = codeLengthCodec.decodeSymbol(reader);
      if (symbol <= 15) {
        combinedLengths.push(symbol);
      } else if (symbol == 16) {
        var repeatPrev = reader.readBits(2) + 3;
        var prev = combinedLengths[combinedLengths.length - 1];
        for (i in 0...repeatPrev) {
          combinedLengths.push(prev);
        }
      } else if (symbol == 17) {
        var repeatZero = reader.readBits(3) + 3;
        for (i in 0...repeatZero) {
          combinedLengths.push(0);
        }
      } else if (symbol == 18) {
        var longZero = reader.readBits(7) + 11;
        for (i in 0...longZero) {
          combinedLengths.push(0);
        }
      } else {
        throw "Invalid code-length symbol while counting";
      }
    }

    var literalLengths = [];
    for (i in 0...hlit) {
      literalLengths.push(combinedLengths[i]);
    }

    var distanceLengths = [];
    for (i in 0...hdist) {
      distanceLengths.push(combinedLengths[hlit + i]);
    }

    var hasDistance = false;
    for (length in distanceLengths) {
      if (length != 0) {
        hasDistance = true;
        break;
      }
    }
    if (!hasDistance) {
      distanceLengths = [1];
    }

    skipCompressedBlock(reader, new RfcHuffmanCodec(literalLengths), new RfcHuffmanCodec(distanceLengths));
  }

  private static function skipCompressedBlock(reader: RfcBitReader, literalCodec: RfcHuffmanCodec, distanceCodec: RfcHuffmanCodec): Void {
    var lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
    var distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];

    while (true) {
      var symbol = literalCodec.decodeSymbol(reader);
      if (symbol < 256) {
        continue;
      }
      if (symbol == 256) {
        return;
      }

      var lengthIndex = symbol - 257;
      if (lengthIndex < 0 || lengthIndex >= lengthExtra.length) {
        throw "Invalid literal/length symbol while counting";
      }
      var extraLengthBits = lengthExtra[lengthIndex];
      if (extraLengthBits > 0) {
        reader.readBits(extraLengthBits);
      }

      var distanceSymbol = distanceCodec.decodeSymbol(reader);
      if (distanceSymbol < 0 || distanceSymbol >= distanceExtra.length) {
        throw "Invalid distance symbol while counting";
      }
      var extraDistanceBits = distanceExtra[distanceSymbol];
      if (extraDistanceBits > 0) {
        reader.readBits(extraDistanceBits);
      }
    }
  }
}
